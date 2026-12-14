#!/bin/bash
#SBATCH --ntasks=1
#SBATCH --time=01:00:00
#SBATCH --mem=12G
#SBATCH --partition=express

echo "Getting Docker image ..."
cap_container -c singularity "tsoelter/rrc-datahub:0.2.0"

echo "Setting up for analysis ..."
OUTPUT_DIR="${CAP_RESULTS_PATH}/multiqc"
mkdir -p "${OUTPUT_DIR}"
OUTPUT_FILE="${OUTPUT_DIR}/multiqc_summary.csv"
REAL_RNASEQ_PATH=$(readlink -f "${CAP_DATA_PATH}/nfcore_rnaseq")

echo "Compiling multiQC metrics ..."
singularity exec --cleanenv \
	--containall \
	-B "${CAP_PROJECT_PATH}" \
	-B "${REAL_RNASEQ_PATH}" \
	"${CAP_CONTAINER_PATH}"/rrc-datahub_0.2.0.sif \
	python3 -u "${CAP_PROJECT_PATH}"/src/06_compile_multiqc_metrics.py \
	--data-path "${REAL_RNASEQ_PATH}" \
	--datasets-file "${CAP_PROJECT_PATH}"/doc/geo_datasets.csv \
	--output "${OUTPUT_FILE}"

echo "Results written to: ${OUTPUT_FILE}"

echo "Compiling Cell Ranger metrics ..."
CELLRANGER_PATH="${CAP_DATA_PATH}/cellranger"
if [[ -d "${CELLRANGER_PATH}" ]]; then
	CELLRANGER_OUTPUT_DIR="${CAP_RESULTS_PATH}/cellranger"
	mkdir -p "${CELLRANGER_OUTPUT_DIR}"
	REAL_CELLRANGER_PATH=$(readlink -f "${CELLRANGER_PATH}")
	singularity exec --cleanenv \
		--containall \
		-B "${CAP_PROJECT_PATH}" \
		-B "${REAL_CELLRANGER_PATH}" \
		"${CAP_CONTAINER_PATH}"/rrc-datahub_0.2.0.sif \
		python3 -u "${CAP_PROJECT_PATH}"/src/06_compile_cellranger_metrics.py \
		--data-path "${REAL_CELLRANGER_PATH}" \
		--datasets-file "${CAP_PROJECT_PATH}"/doc/geo_datasets.csv \
		--output "${CELLRANGER_OUTPUT_DIR}/cellranger_summary.csv"
	echo "Results written to: ${CELLRANGER_OUTPUT_DIR}/cellranger_summary.csv"
else
	echo "No Cell Ranger outputs in ${CELLRANGER_PATH}; skipping."
fi
