#!/bin/bash
### Sample metadata transformation
# Author: Kieran Casper, with AI assistance from Claude (Anthropic)
# Date: April 23, 2026
## Goal: Transform raw BioProject sample metadata TSVs into harmonized,
##       analysis-ready TSVs with normalized column names, controlled
##       vocabulary fields, and derived biological annotations.
##       One transformed TSV is produced per BioProject.
## Reproducibility:
# * GitHub: lasseignelab/rrc-datahub
#
# Inputs:
#   - doc/geo_datasets.csv                  : list of BioProject accession IDs
#   - data/raw-data/<ID>/<ID>_metadata.tsv  : raw metadata from 01_geo_download.R
#   - data/raw-data/<ID>/<ID>_data_type.txt : data type from step 03 (only bulk and sc are transformed)
#
# Outputs:
#   - results/transformed-metadata/<ID>/<ID>_transformed.tsv : harmonized metadata TSV per project
#
# Usage (from project root):
#   cap run -e default -s batch src/05_transform_metadata.sh
#
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem-per-cpu=4G
#SBATCH --time=1:00:00
#SBATCH --partition=short
#SBATCH --array=0-31

# ---------------------------------------------------------------------------
# Resolve dataset ID and paths for this array task
# ---------------------------------------------------------------------------
DATASET=$(cap_array_value "${CAP_PROJECT_PATH}/doc/geo_datasets.csv")
INFILE="${CAP_DATA_PATH}/raw-data/${DATASET}/${DATASET}_metadata.tsv"
OUTDIR="${CAP_RESULTS_PATH}/transformed-metadata/${DATASET}"

# Only datasets that step 04 aligns (bulk, sc) get transformed metadata
DATA_TYPE_FILE="${CAP_DATA_PATH}/raw-data/${DATASET}/${DATASET}_data_type.txt"
if [[ ! -f "${DATA_TYPE_FILE}" ]]; then
	echo "ERROR: ${DATA_TYPE_FILE} not found. Run step 03 first." >&2
	exit 1
fi
DATA_TYPE=$(awk -F'=' '$1 == "data_type" { print $2 }' "${DATA_TYPE_FILE}")
if [[ "${DATA_TYPE}" != "bulk" && "${DATA_TYPE}" != "sc" ]]; then
	echo "Skipping ${DATASET}: data_type=${DATA_TYPE} is not processed in this release."
	exit 0
fi

echo "Processing dataset: ${DATASET}"
mkdir -p "${OUTDIR}"

# ---------------------------------------------------------------------------
# Skip if output already exists (matches project convention).
# Set OVERWRITE=1 to force re-transformation of existing outputs.
# ---------------------------------------------------------------------------
if [[ -f "${OUTDIR}/${DATASET}_transformed.tsv" ]] && [[ "${OVERWRITE}" != "1" ]]; then
	echo "File ${OUTDIR}/${DATASET}_transformed.tsv already exists — skipping. Set OVERWRITE=1 to overwrite."
	exit 0
fi

# ---------------------------------------------------------------------------
# Verify input exists before attempting transformation
# ---------------------------------------------------------------------------
if [[ ! -f "${INFILE}" ]]; then
	echo "ERROR: Input file not found: ${INFILE}" >&2
	exit 1
fi

echo "Transforming metadata for ${DATASET} at $(date) ..."

# ---------------------------------------------------------------------------
# Run the R transformation script inside the project container
# ---------------------------------------------------------------------------
cap_container "acrumley/rrc-datahub:0.1.0"
singularity exec --cleanenv \
	--containall \
	-B "${CAP_PROJECT_PATH}" \
	-B "/data/project/lasseigne_lab" \
	--pwd "${CAP_PROJECT_PATH}" \
	"${CAP_CONTAINER_PATH}"/rrc-datahub_0.1.0.sif \
	Rscript --vanilla "${CAP_PROJECT_PATH}"/src/05_transform_metadata.R \
	"${DATASET}" \
	"${INFILE}" \
	"${OUTDIR}"

echo "Done: ${DATASET} at $(date)"
