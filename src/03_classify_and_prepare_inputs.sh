#!/bin/bash

#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem-per-cpu=2G
#SBATCH --time=2:00:00
#SBATCH --partition=express
#SBATCH --array=0-31

# Classifies each dataset from its reads and prepares the aligner input:
#   bulk      -> nf-core/rnaseq samplesheet (step 04, nf-core/rnaseq)
#   sc        -> Cell Ranger-named FASTQ symlinks (step 04, Cell Ranger)
#   multiome  -> skipped in this release
#   no_fastq  -> skipped (e.g. GEO/SRA provides only BAM files)
# The call is written to data/raw-data/<ID>/<ID>_data_type.txt, which steps 04
# and 05 read.
#
# Classification: the first 16 bp of each read file of one RNA-Seq run are
# matched against the 10x barcode whitelists extracted in step 02.
#   >= 50% of reads match a list -> 10x; the ARC list means multiome gene
#                                    expression, the 3' v4, v3 or v2 list
#                                    means sc
#   <   5% of reads match        -> bulk, unless SRA's librarysource says
#                                    single cell (unsupported library type,
#                                    e.g. Smart-seq2): the step fails
#   anything in between          -> ambiguous: the step fails
# Read length is not used: 10x read 1 is often sequenced to 100 or 150 bp.

dataset=$(cap_array_value "$CAP_PROJECT_PATH/doc/geo_datasets.csv")
fastq_dir="$CAP_DATA_PATH/raw-data/${dataset}"
metadata_file="${fastq_dir}/${dataset}_metadata.tsv"
data_type_file="${fastq_dir}/${dataset}_data_type.txt"
barcode_dir="${CAP_DATA_PATH}/cellranger_refs/barcodes"
whitelists=(3M-3pgex-may-2023 3M-february-2018 737K-august-2016 737K-arc-v1)
n_reads=10000

if [[ ! -f "${metadata_file}" ]]; then
	echo "ERROR: ${metadata_file} not found. Run step 01 first." >&2
	exit 1
fi
for list in "${whitelists[@]}"; do
	if [[ ! -s "${barcode_dir}/${list}.txt" ]]; then
		echo "ERROR: ${barcode_dir}/${list}.txt not found. Run step 02 first." >&2
		exit 1
	fi
done

# One line per RNA-Seq run: run, sample (GSM, else BioSample), librarysource
mapfile -t rna_runs < <(awk -F'\t' 'NR == 1 {
		for (i = 1; i <= NF; i++) {
			h = $i
			gsub(/\r/, "", h)
			if (h == "run") r = i
			if (h == "samplename") s = i
			if (h == "biosample") b = i
			if (h == "librarystrategy") t = i
			if (h == "librarysource") l = i
		}
		next
	}
	{ gsub(/\r/, "") }
	!t || $t == "RNA-Seq" {
		sample = (s && $s != "") ? $s : (b ? $b : $r)
		print $r "\t" sample "\t" (l ? $l : "")
	}' "${metadata_file}")

# FASTQs of one run, in read order (_1, _2, _3), or the single-end file
run_files() {
	local run="$1"
	ls "${fastq_dir}/${run}"_[0-9].fastq.gz 2>/dev/null \
		|| ls "${fastq_dir}/${run}.fastq.gz" 2>/dev/null
}

# Fraction of the first n_reads reads whose first 16 bp are in a whitelist
match_rate() {
	awk 'NR == FNR { c[$1]++; n++; next }
		($1 in c) { hit += c[$1]; delete c[$1] }
		END { printf "%.4f\n", n ? hit / n : 0 }' \
		<(zcat "$1" | head -n $((n_reads * 4)) | awk 'NR % 4 == 2 { print substr($0, 1, 16) }') \
		"$2"
}

# a >= b for decimal numbers
is_ge() {
	awk -v a="$1" -v b="$2" 'BEGIN { exit !(a >= b) }'
}

echo "Classifying ${dataset} ..."
classified_run=""
for line in "${rna_runs[@]}"; do
	run=${line%%$'\t'*}
	mapfile -t files < <(run_files "${run}")
	if ((${#files[@]} > 0)); then
		classified_run=${run}
		library_source=${line##*$'\t'}
		break
	fi
done

if [[ -z "${classified_run}" ]]; then
	echo "No FASTQs found for any RNA-Seq run of ${dataset} (e.g. only BAM files are available). Skipping."
	echo "data_type=no_fastq" >"${data_type_file}"
	exit 0
fi

best_rate=0
best_list=""
barcode_idx=0
for idx in "${!files[@]}"; do
	for list in "${whitelists[@]}"; do
		rate=$(match_rate "${files[idx]}" "${barcode_dir}/${list}.txt")
		echo -e "\t$(basename "${files[idx]}") vs ${list}: ${rate}"
		if ! is_ge "${best_rate}" "${rate}"; then
			best_rate=${rate}
			best_list=${list}
			barcode_idx=${idx}
		fi
	done
done

if is_ge "${best_rate}" 0.5; then
	if [[ "${best_list}" == "737K-arc-v1" ]]; then
		data_type=multiome
	else
		data_type=sc
	fi
elif ! is_ge "${best_rate}" 0.05; then
	if [[ "${library_source}" == *"SINGLE CELL"* ]]; then
		echo "ERROR: SRA labels ${dataset} '${library_source}', but its reads carry no 10x barcodes (best match ${best_rate}). This single-cell library type is not supported." >&2
		exit 1
	fi
	data_type=bulk
else
	echo "ERROR: ambiguous 10x barcode match for ${dataset} (best: ${best_list} ${best_rate}). Inspect the reads before processing." >&2
	exit 1
fi

{
	echo "data_type=${data_type}"
	echo "classified_run=${classified_run}"
	echo "barcode_list=${best_list}"
	echo "barcode_match_rate=${best_rate}"
	echo "barcode_read_index=${barcode_idx}"
} >"${data_type_file}"
echo -e "\t-> ${dataset} classified as ${data_type}"

case "${data_type}" in
	multiome)
		echo "Multiome datasets are not processed in this release. Skipping."
		exit 0
		;;
	sc)
		echo "Creating Cell Ranger FASTQ links for ${dataset} ..."
		cr_dir="${fastq_dir}/cellranger_fastqs"
		rm -rf "${cr_dir}"
		mkdir -p "${cr_dir}"
		declare -A lane
		for line in "${rna_runs[@]}"; do
			IFS=$'\t' read -r run sample _ <<<"${line}"
			sample=$(echo "${sample}" | tr -c 'A-Za-z0-9_\n-' '_')
			mapfile -t files < <(run_files "${run}")
			if ((${#files[@]} < 2)); then
				echo "ERROR: run ${run} has ${#files[@]} FASTQ file(s); 10x data needs a barcode read and a cDNA read." >&2
				exit 1
			fi
			# cDNA read follows the barcode read (_1/_2, or I1/_2/_3); else precedes it
			if ((barcode_idx + 1 < ${#files[@]})); then
				cdna_idx=$((barcode_idx + 1))
			else
				cdna_idx=$((barcode_idx - 1))
			fi
			lane[${sample}]=$((${lane[${sample}]:-0} + 1))
			lane_id=$(printf '%03d' "${lane[${sample}]}")
			mkdir -p "${cr_dir}/${sample}"
			ln -s "../../$(basename "${files[barcode_idx]}")" \
				"${cr_dir}/${sample}/${sample}_S1_L${lane_id}_R1_001.fastq.gz"
			ln -s "../../$(basename "${files[cdna_idx]}")" \
				"${cr_dir}/${sample}/${sample}_S1_L${lane_id}_R2_001.fastq.gz"
		done
		echo -e "\tLinked ${#rna_runs[@]} run(s) into $(find "${cr_dir}" -mindepth 1 -maxdepth 1 -type d | wc -l) sample(s)"
		exit 0
		;;
esac

echo "Downloading helper script for creating samplesheet ..."
file="$CAP_PROJECT_PATH/src/03_fastq_dir_to_samplesheet.py"
url="https://raw.githubusercontent.com/nf-core/rnaseq/refs/heads/master/bin/fastq_dir_to_samplesheet.py"
[ -f "$file" ] || wget -O "$file" "$url"

echo "Creating samplesheet for ${dataset} ..."
cd "$fastq_dir" || exit

if ls -- *_1.fastq.gz 1>/dev/null 2>&1; then
	python3 "$file" "$fastq_dir" "$fastq_dir/samplesheet.csv" \
		-r1 "_1.fastq.gz" \
		-r2 "_2.fastq.gz"
else
	python3 "$file" "$fastq_dir" "$fastq_dir/samplesheet.csv" \
		-r1 ".fastq.gz" \
		-se
fi

sed -i 's|/[^,]*/data/raw-data/|../data/raw-data/|g' "$fastq_dir/samplesheet.csv"

echo -e "\tSamplesheet created successfully"
