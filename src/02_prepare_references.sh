#!/bin/bash

#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --time=12:00:00
#SBATCH --mem=64G
#SBATCH --partition=medium

# GRCm39 M37 release
cap_data_download \
  --unzip \
  --md5sum="702e27a8727db66cd23e9f66f5aa1d38" \
  --subdirectory "GRCm39_M37" \
  "https://ftp.ebi.ac.uk/pub/databases/gencode/Gencode_mouse/release_M37/gencode.vM37.primary_assembly.annotation.gtf.gz"

cap_data_download \
  --unzip \
  --md5sum="551c3d4ad6da2503ae0b7ebfe02a2c3c" \
  --subdirectory "GRCm39_M37" \
  "https://ftp.ebi.ac.uk/pub/databases/gencode/Gencode_mouse/release_M37/GRCm39.primary_assembly.genome.fa.gz"

# GRCh38 v50 release
cap_data_download \
  --unzip \
  --md5sum="4e6bbda4b74c9033d0f1209581c8b97d" \
  --subdirectory "GRCh38_v50" \
  "https://ftp.ebi.ac.uk/pub/databases/gencode/Gencode_human/release_50/gencode.v50.primary_assembly.annotation.gtf.gz"
  
cap_data_download \
  --unzip \
  --md5sum="da1a11258be075cfa7af718162c894e7" \
  --subdirectory "GRCh38_v50" \
  "https://ftp.ebi.ac.uk/pub/databases/gencode/Gencode_human/release_50/GRCh38.primary_assembly.genome.fa.gz"

# Cell Ranger references (single-cell datasets)
# Built from the same GENCODE FASTA and GTF files as the bulk references above,
# so gene IDs match between bulk and single-cell datasets. Gene biotypes are
# filtered with mkgtf as in 10x Genomics' own reference builds.
echo "Getting Cell Ranger container ..."
cap_container -c singularity "etycksen/cellranger:${CELLRANGER_VERSION}"
cellranger_sif="${CAP_CONTAINER_PATH}/cellranger_${CELLRANGER_VERSION}.sif"
refs_dir="${CAP_DATA_PATH}/cellranger_refs"
mkdir -p "${refs_dir}"
refs_dir=$(readlink -f "${refs_dir}")

build_cellranger_ref() {
	local genome="$1" source_dir fasta gtf
	source_dir=$(readlink -f "${CAP_DATA_PATH}/${genome}")
	fasta="${source_dir}/$2"
	gtf="${source_dir}/$3"
	if [[ -f "${refs_dir}/${genome}/reference.json" ]]; then
		echo "Cell Ranger reference ${refs_dir}/${genome} already exists"
		return 0
	fi
	echo "Building Cell Ranger reference ${genome} ..."
	rm -rf "${refs_dir:?}/${genome}"
	singularity exec --cleanenv \
		--containall \
		-B "${source_dir}" \
		-B "${refs_dir}" \
		--pwd "${refs_dir}" \
		"${cellranger_sif}" \
		cellranger mkgtf "${gtf}" "${refs_dir}/${genome}_filtered.gtf" \
		--attribute=gene_type:protein_coding \
		--attribute=gene_type:protein_coding_LoF \
		--attribute=gene_type:lncRNA \
		--attribute=gene_type:IG_C_gene \
		--attribute=gene_type:IG_D_gene \
		--attribute=gene_type:IG_J_gene \
		--attribute=gene_type:IG_LV_gene \
		--attribute=gene_type:IG_V_gene \
		--attribute=gene_type:IG_V_pseudogene \
		--attribute=gene_type:IG_J_pseudogene \
		--attribute=gene_type:IG_C_pseudogene \
		--attribute=gene_type:TR_C_gene \
		--attribute=gene_type:TR_D_gene \
		--attribute=gene_type:TR_J_gene \
		--attribute=gene_type:TR_V_gene \
		--attribute=gene_type:TR_V_pseudogene \
		--attribute=gene_type:TR_J_pseudogene || return 1
	singularity exec --cleanenv \
		--containall \
		-B "${source_dir}" \
		-B "${refs_dir}" \
		--pwd "${refs_dir}" \
		"${cellranger_sif}" \
		cellranger mkref \
		--genome="${genome}" \
		--fasta="${fasta}" \
		--genes="${refs_dir}/${genome}_filtered.gtf" \
		--nthreads="${SLURM_CPUS_PER_TASK:-1}" \
		--memgb=60
}

build_cellranger_ref "GRCm39_M37" \
	"GRCm39.primary_assembly.genome.fa" \
	"gencode.vM37.primary_assembly.annotation.gtf" || exit 1
build_cellranger_ref "GRCh38_v50" \
	"GRCh38.primary_assembly.genome.fa" \
	"gencode.v50.primary_assembly.annotation.gtf" || exit 1

# 10x barcode whitelists, used by step 03 to classify datasets as bulk,
# single-cell (3' v4, v3 or v2 chemistry) or multiome gene expression (ARC).
echo "Extracting 10x barcode whitelists ..."
barcode_dir="${refs_dir}/barcodes"
mkdir -p "${barcode_dir}"
for list in 3M-3pgex-may-2023 3M-february-2018 737K-august-2016 737K-arc-v1; do
	if [[ -s "${barcode_dir}/${list}.txt" ]]; then
		echo "Barcode list ${list} already extracted"
		continue
	fi
	# shellcheck disable=SC2016 # $1 and $root expand inside the container
	singularity exec --cleanenv \
		--containall \
		"${cellranger_sif}" \
		bash -c 'root=$(dirname "$(dirname "$(readlink -f "$(command -v cellranger)")")")
			file=$(find "${root}" -type f -path "*/barcodes/$1*" | sort | head -1)
			[[ -n "${file}" ]] || { echo "ERROR: barcode list $1 not found under ${root}" >&2; exit 1; }
			echo "Using ${file}" >&2
			zcat -f "${file}"' _ "${list}" \
		| cut -f1 >"${barcode_dir}/${list}.txt.tmp"
	if [[ ! -s "${barcode_dir}/${list}.txt.tmp" ]]; then
		echo "ERROR: failed to extract barcode list ${list}" >&2
		exit 1
	fi
	mv "${barcode_dir}/${list}.txt.tmp" "${barcode_dir}/${list}.txt"
done
