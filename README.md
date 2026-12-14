README
================
2026-09-21

# PKD RRC DataHub

## Authors

**Tabea M. Soelter<sup>1</sup>, Anthony B. Crumley<sup>1</sup>, Kieran
Casper<sup>1</sup>, Elizabeth Okunbor<sup>1</sup>, Brittany N.
Lasseigne<sup>1</sup>**

1.  Department of Cell, Developmental and Integrative Biology, Heersink
    School of Medicine, The University of Alabama at Birmingham,
    Birmingham, Alabama, United States of America

## Purpose

This repository contains the data processing pipeline for the **PKD RRC
DataHub**, a community resource for polycystic kidney disease (PKD)
research. The pipeline downloads public transcriptomic datasets, aligns
them against a reference genome, and compiles QC and sample metadata
into a format ready for ingestion into the DataHub web platform. All
steps run through the CAPTURE framework for reproducibility.

## Input Data

DataHub 0.1 is *Mus musculus*-only Illumina bulk RNA-seq; future
releases will expand to additional species and sequencing types.

| BioProject Accession | Species | Sequencing type | Original publication |
|----|----|----|----|
| PRJNA629819 | Mus musculus | Bulk RNA-seq | Zhang et al., 2021 |
| PRJNA285844 | Mus musculus | Bulk RNA-seq | Lakhia et al., 2016 |
| PRJNA556224 | Mus musculus | Bulk RNA-seq | Lee et al., 2019 |
| PRJNA805542 | Mus musculus | Bulk RNA-seq | Lakhia et al., 2022 |
| PRJNA857739 | Mus musculus | Bulk RNA-seq | Swenson-Fields et al., 2022 |
| PRJNA745972 | Mus musculus | Bulk RNA-seq | Friedrich et al., 2021 |
| PRJNA543107 | Mus musculus | Bulk RNA-seq | Olson et al., 2019 |
| PRJNA353115 | Mus musculus | Bulk RNA-seq | Hajarnis et al., 2017 |
| PRJNA342113 | Mus musculus | Bulk RNA-seq | Woo et al., 2017 |
| PRJNA805547 | Mus musculus | Bulk RNA-seq | Lakhia & Ramalingam et al., 2022 |
| PRJNA573926 | Mus musculus | Bulk RNA-seq | Lakhia et al., 2020 |
| PRJNA428970 | Mus musculus | Bulk RNA-seq | Aboudehen et al., 2018 |
| PRJNA637874 | Mus musculus | Bulk RNA-seq | Dixon et al., 2020 |
| PRJNA556227 | Mus musculus | Bulk RNA-seq | Lee et al., 2019 |
| PRJNA1225177 | Homo sapiens | Bulk RNA-seq | Decuypere et al., 2025 |
| PRJNA891209 | Homo sapiens | Bulk RNA-seq | Mae et al., 2023 |
| PRJNA952259 | Homo sapiens | Bulk RNA-seq | Guo et al., 2026 |
| PRJNA556225 | Homo sapiens | Bulk RNA-seq | Lee et al., 2019 |
| PRJNA1259002 | Homo sapiens | Bulk RNA-seq | Guo et al., 2026 |
| PRJNA802014 | Homo sapiens | Bulk RNA-seq | Tran et al., 2022 |
| PRJNA594607 | Homo sapiens | Bulk RNA-seq | Lu et al., 2020 |
| PRJNA1207576 | Homo sapiens | Bulk RNA-seq | Scarlat et al., 2025 |
| PRJNA1091688 | Homo sapiens | Bulk RNA-seq | Tran et al., 2026 |
| PRJNA761104 | Homo sapiens | Bulk RNA-seq | Dang et al., 2022 |

## Data Directory Structure

    data/
    ├── RefGenomeFiles/              # Reference genome files, varies by species
    ├── cellranger_refs/          # Cell Ranger references (one per genome) and 10x barcode lists
    ├── cellranger/               # Cell Ranger outputs, one subdirectory per single-cell dataset
    ├── nfcore_rnaseq/           # Alignment outputs, one subdirectory per dataset
    │   └── <BioProject ID>/     # nf-core/rnaseq output files for that dataset
    └── raw-data/                # Raw downloaded inputs, one subdirectory per dataset
        └── <BioProject ID>/
            ├── *_metadata.tsv   # Dataset-specific metadata
            ├── *_data_type.txt  # Data type assigned by step 03 (bulk, sc, multiome, no_fastq)
            ├── cellranger_fastqs/  # Cell Ranger-named FASTQ links (sc datasets only)
            ├── *_urls_and_md5s.tsv   # Download URLs and MD5 checksums
            ├── samplesheet.csv  # nf-core/rnaseq samplesheet
            └── *.fastq.gz       # Raw FASTQ files

## Scripts

This pipeline is run via the CAPTURE framework and depends on:  
- CAPTURE (`cap` CLI) for reproducible batch execution and
verification  
- Conda (environment created in step 3)  
- `nf-core/rnaseq` for bulk alignment
- Cell Ranger (`etycksen/cellranger` container) for single-cell alignment

**Script tree:**

| Script | Description |
|----|----|
| `src/00_create_conda_env.sh` | Creates the conda environment used for downstream data alignment |
| `src/01_geo_download.sh` | Downloads raw RNA-seq data from GEO |
| `src/02_prepare_references.sh` | Downloads the reference genomes, builds the Cell Ranger references and extracts the 10x barcode lists |
| `src/03_classify_and_prepare_inputs.sh` | Classifies each dataset from its reads (bulk, sc, multiome, no_fastq) and prepares nf-core/rnaseq samplesheets (bulk) or Cell Ranger FASTQ links (sc) |
| `src/04_align_datasets.sh` | Aligns bulk datasets with nf-core/rnaseq and single-cell datasets with Cell Ranger |
| `src/05_transform_metadata.sh` | Reshapes/transforms sample metadata |
| `src/06_compile_qc_metrics.sh` | Compiles MultiQC QC metrics (bulk) and Cell Ranger metrics (sc) across datasets |

## Tool & Reference Versions

- CAPTURE: v1.0.0
- nf-core/rnaseq: v3.25.0
- Cell Ranger: v10.1.0 (set by `CELLRANGER_VERSION` in `.caprc`)
- Reference genomes: GRCm39, release M37. GRCh38, release 50.
- All other tools are containerized (conda/Docker). Please see pipeline
  configs for exact pinned versions.

## Pipeline Execution Guide

Run each step in order. Each step includes a verification command run it
and check the diff before moving to the next step.

### Adding a new dataset

To add a new dataset to the pipeline:

1.  Add a new row to `doc/geo_datasets.csv` with the new dataset’s
    information.
2.  Update the `#SBATCH --array` value in each pipeline script under
    `src/` so it matches the total number of rows in
    `doc/geo_datasets.csv`.

You do not need to say whether a dataset is bulk or single-cell. Step 03
classifies every dataset from its reads by matching them against the 10x
barcode lists, writes the result to
`data/raw-data/<ID>/<ID>_data_type.txt`, and later steps skip datasets
they do not process (multiome, or no FASTQs available).

### 1. Data download

Downloads raw data from GEO.

``` bash
cap run -e default -s batch src/01_geo_download.sh
```

**Verify:**

``` bash
cap verify -s batch verifications/01_geo_download.sh
```

Once verification finishes, run:

``` bash
git diff verifications/01_geo_download.out
```

### 2. Reference genome download

Downloads the reference genome used for alignment.

``` bash
cap run -e default -s batch src/02_prepare_references.sh
```

**Verify:**

``` bash
cap verify verifications/02_prepare_references.sh
```

Once verification finishes, run:

``` bash
git diff verifications/02_prepare_references.out
```

### 3. Data alignment

Creates the conda environment, classifies each dataset, and prepares its alignment input. Step 03 needs the outputs of steps 01 and 02.

``` bash
cap run -e default -s batch src/00_create_conda_env.sh
cap run -e default -s batch src/03_classify_and_prepare_inputs.sh
```

Once both finish, run the alignment pipeline:

``` bash
cap run -e default -s batch src/04_align_datasets.sh
```

**Verify:**

``` bash
cap verify -s batch verifications/04_align_datasets.sh
```

Once verification finishes, run:

``` bash
git diff verifications/04_align_datasets.out
```

### 4. Transform metadata

``` bash
cap run -e default -s batch src/05_transform_metadata.sh
```

**Verify:**

``` bash
cap verify -s batch verifications/05_transform_metadata.sh
```

Once verification finishes, run:

``` bash
git diff verifications/05_transform_metadata.out
```

### 5. QC metadata compilation

Compiles MultiQC metrics across datasets.

``` bash
cap run -e default -s batch src/06_compile_qc_metrics.sh
```

**Verify:**

``` bash
cap verify verifications/06_compile_qc_metrics.sh
```

Once verification finishes, run:

``` bash
git diff verifications/06_compile_qc_metrics.out
```

## Output

Processed gene expression matrices generated by this pipeline are
archived on Zenodo for reuse in independent analyses: \[DOI link to be
added\].

## Lasseigne Lab

[What is Happening in the Lasseigne Lab?](https://www.lasseigne.org/)

## Funding

This work was supported by NIH grant 2U54DK126087-06.

## Related Work

This pipeline feeds the [PKD RRC DataHub web
application](https://github.com/lasseignelab/rrc-datahub-web), where the
processed data is visualized and made available to the research
community.

## Contact

For questions or issues, please open an issue on this repository’s
GitHub Issues page.

## Acknowledgements

We would like to thank all members of the Lasseigne lab and the UAB/CHOP
PKD group for their feedback on this project.

## License

This repository is licensed under the MIT License, see LICENSE
documentation within this repository for more details.
