#!/bin/bash

#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --mem-per-cpu=12G
#SBATCH --cpus-per-task=12
#SBATCH --time=48:00:00
#SBATCH --partition=medium
#SBATCH --array=0-31%3

# Aligns each dataset according to the data type assigned in step 03:
#   bulk -> nf-core/rnaseq
#   sc   -> Cell Ranger count, one run per sample
#   other types (multiome, no_fastq) are skipped.
# The results of the nf-core/rnaseq pipeline are not fully reproducible.
# Processed outputs will be available on Zenodo to allow for downstream
# reproducibility of our results.
dataset=$(cap_array_value "$CAP_PROJECT_PATH/doc/geo_datasets.csv")
data_type_file="${CAP_DATA_PATH}/raw-data/${dataset}/${dataset}_data_type.txt"
if [[ ! -f "${data_type_file}" ]]; then
	echo "ERROR: ${data_type_file} not found. Run step 03 first." >&2
	exit 1
fi
data_type=$(awk -F'=' '$1 == "data_type" { print $2 }' "${data_type_file}")
if [[ "${data_type}" != "bulk" && "${data_type}" != "sc" ]]; then
	echo "Skipping ${dataset}: data_type=${data_type} is not aligned in this release."
	exit 0
fi
samplesheet="${CAP_DATA_PATH}/raw-data/$dataset/samplesheet.csv"
metadata_file="${CAP_DATA_PATH}/raw-data/${dataset}/${dataset}_metadata.tsv"
scientific_name=$(awk -F'\t' 'NR==1{for(i=1;i<=NF;i++){h=$i;gsub(/\r/,"",h);if(h=="scientificname")c=i}next}{v=$c;gsub(/\r/,"",v);print v;exit}' "$metadata_file")
case "$scientific_name" in
    "Mus musculus") gtf="${CAP_DATA_PATH}/GRCm39_M37/gencode.vM37.primary_assembly.annotation.gtf"; fasta="${CAP_DATA_PATH}/GRCm39_M37/GRCm39.primary_assembly.genome.fa"; cellranger_ref="${CAP_DATA_PATH}/cellranger_refs/GRCm39_M37" ;;
    "Homo sapiens") gtf="${CAP_DATA_PATH}/GRCh38_v50/gencode.v50.primary_assembly.annotation.gtf"; fasta="${CAP_DATA_PATH}/GRCh38_v50/GRCh38.primary_assembly.genome.fa"; cellranger_ref="${CAP_DATA_PATH}/cellranger_refs/GRCh38_v50" ;;
    *) echo "ERROR: unrecognized scientificname '${scientific_name}' for dataset ${dataset}" >&2; exit 1 ;;
esac

if [[ "${data_type}" == "sc" ]]; then
	echo "Aligning ${dataset} with Cell Ranger ${CELLRANGER_VERSION} ..."
	cap_container -c singularity "etycksen/cellranger:${CELLRANGER_VERSION}"
	fastq_root=$(readlink -f "${CAP_DATA_PATH}/raw-data/${dataset}")
	ref_dir=$(readlink -f "${cellranger_ref}")
	cr_out="${CAP_DATA_PATH}/cellranger/${dataset}"
	mkdir -p "${cr_out}"
	cr_out=$(readlink -f "${cr_out}")
	if [[ ! -f "${ref_dir}/reference.json" ]]; then
		echo "ERROR: Cell Ranger reference ${cellranger_ref} not found. Run step 02 first." >&2
		exit 1
	fi
	shopt -s nullglob
	sample_dirs=("${fastq_root}"/cellranger_fastqs/*/)
	if ((${#sample_dirs[@]} == 0)); then
		echo "ERROR: no Cell Ranger FASTQ links for ${dataset}. Run step 03 first." >&2
		exit 1
	fi
	status=0
	for sample_dir in "${sample_dirs[@]}"; do
		sample=$(basename "${sample_dir}")
		if [[ -f "${cr_out}/${sample}/outs/metrics_summary.csv" ]]; then
			echo -e "\t${sample} already aligned"
			continue
		fi
		echo -e "\tRunning cellranger count for ${sample} ..."
		rm -rf "${cr_out:?}/${sample}"
		singularity exec --cleanenv \
			--containall \
			-B "${fastq_root}" \
			-B "${ref_dir}" \
			-B "${cr_out}" \
			--pwd "${cr_out}" \
			"${CAP_CONTAINER_PATH}/cellranger_${CELLRANGER_VERSION}.sif" \
			cellranger count \
			--id="${sample}" \
			--transcriptome="${ref_dir}" \
			--fastqs="${sample_dir%/}" \
			--sample="${sample}" \
			--include-introns=true \
			--create-bam=false \
			--nosecondary \
			--localcores="${SLURM_CPUS_PER_TASK}" \
			--localmem=128 \
			|| {
				echo "ERROR: cellranger count failed for ${sample}" >&2
				status=1
			}
	done
	exit ${status}
fi

echo "Setting up for alignment with the nf-core/rnaseq pipeline ..."
out_dir="${CAP_DATA_PATH}/nfcore_rnaseq/$dataset"
mkdir -p "$out_dir"
profile="${NEXTFLOW_PROFILE:-singularity}"

echo "Aligning ${dataset} to the reference genome ..."
ml Anaconda3
conda activate rrc-datahub-nextflow-v26_04_0

working_directory="$CAP_PROJECT_PATH/work/04_run_nfcore_rnaseq/$dataset"
mkdir -p "$working_directory"

export NXF_CACHE_DIR="$working_directory"

nextflow run nf-core/rnaseq -r "${NFCORE_RNASEQ_VERSION}" \
	-c "${CAP_PROJECT_PATH}/config/nextflow.config" \
	--input "${samplesheet}" \
	--outdir "${out_dir}" \
	--gtf "${gtf}" \
	--fasta "${fasta}" \
	--aligner star_salmon \
	--pseudo_aligner salmon \
	-w "${working_directory}" \
	-profile "${profile}"

exit_code=$?

if [[ $exit_code -eq 0 ]]; then
	rm -rf "$working_directory"
else
	echo "Pipeline failed — preserving working directory"
fi

exit $exit_code
