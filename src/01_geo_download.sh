#!/bin/bash
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem-per-cpu=4G
#SBATCH --time=50:00:00
#SBATCH --partition=medium
#SBATCH --array=0-23
# No %N on the array: metadata is throttled in-script, downloads are not.

# ---- Settings (override via environment only for testing) ----
META_SLOTS="${META_SLOTS:-3}"                 # max concurrent metadata fetches
META_COOLDOWN="${META_COOLDOWN:-0}"           # seconds to hold slot after a fetch (0 = off)
STALE_AFTER_MIN="${STALE_AFTER_MIN:-10}"      # only consider a slot stale after this age
POLL_BASE="${POLL_BASE:-20}"                  # poll interval = POLL_BASE + random(POLL_JITTER)
POLL_JITTER="${POLL_JITTER:-20}"
POLLS_PER_RECLAIM="${POLLS_PER_RECLAIM:-4}"   # stale check only every Nth poll (limits squeue load)
META_RETRIES="${META_RETRIES:-3}"             # attempts per dataset for the metadata fetch
META_RETRY_SLEEP_BASE="${META_RETRY_SLEEP_BASE:-60}"   # sleep before retry n = n * this
LOOKUP_TRIES="${LOOKUP_TRIES:-5}"                 # retries if cap_array_value returns nothing
LOOKUP_SLEEP_MAX="${LOOKUP_SLEEP_MAX:-10}"         # random 1..N s between lookup retries
LOCKROOT="${CAP_DATA_PATH}/raw-data/.geo_locks"

echo "Creating output directory ..."
CSV="${CAP_PROJECT_PATH}/doc/geo_datasets.csv"
if [[ ! -f "${CSV}" ]]; then
	echo "ERROR: ${CSV} not found" >&2
	exit 1
fi
# Array index past the end of the CSV (array range larger than the dataset list): harmless, skip.
N_ROWS=$(awk 'END { print NR }' "${CSV}")
if ((SLURM_ARRAY_TASK_ID >= N_ROWS)); then
	echo "WARNING: array index ${SLURM_ARRAY_TASK_ID} is beyond the ${N_ROWS} row(s) in ${CSV} (--array larger than the dataset list?). Nothing to do."
	exit 0
fi

# Index is inside the file, so an empty name is a real problem: retry, then fail loudly.
DATASET=""
for ((try = 1; try <= LOOKUP_TRIES; try++)); do
	DATASET=$(cap_array_value "${CSV}")
	[[ -n "${DATASET}" ]] && break
	echo "WARNING: cap_array_value returned nothing for array index ${SLURM_ARRAY_TASK_ID} (try ${try}/${LOOKUP_TRIES}) on $(hostname)" >&2
	sleep $((1 + RANDOM % LOOKUP_SLEEP_MAX))
done
if [[ -z "${DATASET}" ]]; then
	echo "ERROR: no dataset for array index ${SLURM_ARRAY_TASK_ID} after ${LOOKUP_TRIES} tries; not running anything for this task." >&2
	exit 1
fi
OUTDIR="${CAP_DATA_PATH}/raw-data/${DATASET}"
mkdir -p "${OUTDIR}" "${LOCKROOT}"
echo -e "\tFastq files for ${DATASET} will be saved to ${OUTDIR}"

# ======================================================================
# Counting semaphore built on mkdir (atomic, works on shared filesystems).
# A slot is a directory ${LOCKROOT}/<name>/slot.N holding an "owner" file
# with the Slurm job id of the holder.
# ======================================================================
HELD_SLOT=""

release_slot() {
	[[ -n "${HELD_SLOT}" ]] || return 0
	if [[ -f "${HELD_SLOT}/owner" && "$(<"${HELD_SLOT}/owner")" == "${SLURM_JOB_ID}" ]]; then
		rm -rf "${HELD_SLOT}"
		echo "Released ${HELD_SLOT} at $(date)"
	fi
	HELD_SLOT=""
}
trap release_slot EXIT
trap 'release_slot; exit 143' TERM INT

# Remove a slot whose owner job no longer exists (SIGKILL, node failure, ...).
reclaim_if_stale() {
	local d="$1" owner="" out rc moved
	[[ -d "${d}" ]] || return 0
	# Young slots are never touched (also protects the mkdir -> write-owner window).
	[[ -n "$(find "${d}" -maxdepth 0 -mmin +"${STALE_AFTER_MIN}" 2>/dev/null)" ]] || return 0
	[[ -f "${d}/owner" ]] && owner=$(<"${d}/owner")

	if [[ -n "${owner}" ]]; then
		command -v squeue >/dev/null 2>&1 || return 0   # cannot verify -> never reclaim
		out=$(squeue -h -j "${owner}" 2>&1)
		rc=$?
		# Stale only if squeue worked and shows nothing, or says the job id is unknown.
		if ! { [[ ${rc} -eq 0 && -z "${out}" ]] || [[ "${out}" == *"Invalid job id"* ]]; }; then
			return 0
		fi
	fi
	# (old slot with no owner recorded also falls through: holder died before writing it)

	moved="${d}.stale.${SLURM_JOB_ID}"
	if mv "${d}" "${moved}" 2>/dev/null; then   # atomic: only one reclaimer wins
		if [[ -n "${owner}" && -f "${moved}/owner" && "$(<"${moved}/owner")" != "${owner}" ]]; then
			mv "${moved}" "${d}" 2>/dev/null || rm -rf "${moved}"   # grabbed a fresh slot by mistake
		else
			rm -rf "${moved}"
			echo "Reclaimed stale slot ${d} (owner '${owner:-none}')"
		fi
	fi
}

# acquire_slot <name> <nslots>
acquire_slot() {
	local name="$1" nslots="$2" s d polls=0
	mkdir -p "${LOCKROOT}/${name}"
	while true; do
		for ((s = 0; s < nslots; s++)); do
			d="${LOCKROOT}/${name}/slot.${s}"
			if mkdir "${d}" 2>/dev/null; then
				echo "${SLURM_JOB_ID}" >"${d}/owner"
				HELD_SLOT="${d}"
				return 0
			fi
			# Requeued job: a slot already owned by this same job id is ours (previous attempt died).
			if [[ -f "${d}/owner" && "$(<"${d}/owner")" == "${SLURM_JOB_ID}" ]]; then
				HELD_SLOT="${d}"
				return 0
			fi
		done
		polls=$((polls + 1))
		if ((polls % POLLS_PER_RECLAIM == 0)); then
			for ((s = 0; s < nslots; s++)); do
				reclaim_if_stale "${LOCKROOT}/${name}/slot.${s}"
			done
		fi
		sleep $((POLL_BASE + RANDOM % POLL_JITTER))
	done
}

# ======================================================================
# Metadata (throttled to META_SLOTS at a time)
# ======================================================================
# get_bioproject_metadata() only warns (exit 0) if the ENA lookup fails, and then writes a
# file WITHOUT fastq_ftp/fastq_md5 in columns 2-3. Never trust a metadata file without checking.
META_FILE="${OUTDIR}/${DATASET}_metadata.tsv"
metadata_ok() {
	[[ -f "$1" ]] && head -n 1 "$1" |
		awk -F'\t' 'NR == 1 { ok = ($2 == "fastq_ftp" && $3 == "fastq_md5") } END { exit !ok }'
}

if metadata_ok "${META_FILE}"; then
	echo "File ${META_FILE} already exists"
else
	if [[ -f "${META_FILE}" ]]; then
		echo "WARNING: ${META_FILE} lacks fastq_ftp/fastq_md5 in columns 2-3; removing and refetching"
		rm -f "${META_FILE}" "${OUTDIR}/${DATASET}_urls_and_md5s.tsv"
	fi
	# cap_container may pull the image on first use; do it one task at a time so
	# simultaneous tasks cannot race on the same .sif file.
	acquire_slot container 1
	cap_container "acrumley/rrc-datahub:0.1.0"
	release_slot

	attempt=1
	while true; do
		echo "Waiting for a metadata slot (attempt ${attempt}/${META_RETRIES}) at $(date) ..."
		acquire_slot metadata "${META_SLOTS}"
		echo "Got ${HELD_SLOT} at $(date). Fetching metadata for ${DATASET} ..."

		singularity exec --cleanenv \
			--containall \
			-B "${CAP_PROJECT_PATH}" \
			--pwd "${CAP_PROJECT_PATH}" \
			"${CAP_CONTAINER_PATH}"/rrc-datahub_0.1.0.sif \
			Rscript --vanilla "${CAP_PROJECT_PATH}"/src/01_geo_download.R \
			"${DATASET}" \
			"${OUTDIR}"
		meta_status=$?

		[[ ${META_COOLDOWN} -gt 0 ]] && sleep "${META_COOLDOWN}"
		release_slot   # free the slot before retrying or downloading

		if [[ ${meta_status} -eq 0 ]] && metadata_ok "${META_FILE}"; then
			break
		fi

		echo "WARNING: metadata fetch for ${DATASET} failed on attempt ${attempt}/${META_RETRIES} (R exit ${meta_status}, or no fastq_ftp/fastq_md5 in columns 2-3: ENA/NCBI error?)" >&2
		rm -f "${META_FILE}" "${OUTDIR}/${DATASET}_urls_and_md5s.tsv"
		if [[ ${attempt} -ge ${META_RETRIES} ]]; then
			echo "ERROR: metadata fetch failed for ${DATASET} after ${META_RETRIES} attempts" >&2
			exit 1
		fi
		attempt=$((attempt + 1))
		sleep $((attempt * META_RETRY_SLEEP_BASE))
	done
fi

# Runs with no ENA match get an empty fastq_ftp and would be skipped silently below.
n_missing=$(awk -F'\t' 'NR > 1 && $2 == "" { n++ } END { print n + 0 }' "${META_FILE}")
if [[ ${n_missing} -gt 0 ]]; then
	echo "WARNING: ${n_missing} run(s) in ${DATASET} have no ENA fastq link and will not be downloaded"
fi

if [[ -f "${OUTDIR}/${DATASET}_urls_and_md5s.tsv" ]]; then
	echo "File ${OUTDIR}/${DATASET}_urls_and_md5s.tsv already exists"
else
	echo "Extracting URLs and MD5 checksums..."
	awk -F '\t' '{
      if (NR > 1) print $2 "\t" $3
    }' "${OUTDIR}/${DATASET}_metadata.tsv" >"${OUTDIR}/${DATASET}_urls_and_md5s.tsv"
fi

# ======================================================================
# FASTQ download (unthrottled)
# ======================================================================
echo "Downloading and verifying files ..."
MAX_RETRIES=5
n_failed=0
while IFS=$'\t' read -r urls md5s; do
	IFS=';' read -ra url_array <<<"$urls"
	IFS=';' read -ra md5_array <<<"$md5s"
	for i in "${!url_array[@]}"; do
		url="https://${url_array[i]}"
		md5="${md5_array[i]}"
		filename=$(basename "$url")
		filepath="${OUTDIR}/${filename}"

		attempt=1
		success=false
		while [[ $attempt -le $MAX_RETRIES ]]; do
			echo "Downloading $filename from ENA (attempt ${attempt}/${MAX_RETRIES}) ..."
			if (cap_data_download --md5sum="${md5}" --subdirectory "raw-data/${DATASET}" "${url}"); then
				if [[ -f "${filepath}" ]]; then
					actual_md5=$(md5sum "${filepath}" | awk '{print $1}')
					if [[ "${actual_md5}" == "${md5}" ]]; then
						echo "  -> ${filename} verified (md5 match)"
						success=true
						break
					else
						echo "  -> WARNING: md5 mismatch for ${filename} (expected ${md5}, got ${actual_md5}). Removing and retrying."
						rm -f "${filepath}"
					fi
				else
					echo "  -> WARNING: ${filename} not found after reported success. Retrying."
				fi
			else
				echo "  -> cap_data_download failed for ${filename}. Removing any partial file and retrying."
				rm -f "${filepath}"
			fi
			attempt=$((attempt + 1))
			sleep $((attempt * 30))
		done

		if [[ "${success}" != true ]]; then
			echo "ERROR: Failed to download and verify ${filename} after ${MAX_RETRIES} attempts." >&2
			n_failed=$((n_failed + 1))
		fi
	done
done <"${OUTDIR}/${DATASET}_urls_and_md5s.tsv"

if [[ ${n_failed} -gt 0 ]]; then
	echo "ERROR: ${n_failed} file(s) failed for ${DATASET}" >&2
	exit 1
fi
echo "All files downloaded and verified for ${DATASET}"
