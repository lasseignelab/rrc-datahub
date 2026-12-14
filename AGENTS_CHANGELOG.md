# AGENTS_CHANGELOG.md

Log of changes made by coding agents. Newest entries first.

Each entry should record what changed, why, and anything a future agent or
reviewer would otherwise have to rediscover, such as follow-up work left
undone or decisions that were deliberately deferred.

## 2026-12-14

### Add single-cell (Cell Ranger) processing with automatic data-type classification

Branch `add-single-cell` adds 8 single-cell BioProjects to `doc/geo_datasets.csv`.
To process them without a hand-curated type column or overrides file:

- **01**: `*_urls_and_md5s.tsv` now keeps RNA-Seq runs only (`librarystrategy`),
  so ATAC runs are not downloaded. Existing `*_urls_and_md5s.tsv` files are not
  regenerated; ATAC FASTQs already downloaded for PRJNA1117459 and PRJNA771425
  are ignored by later steps and can be deleted.
- **02**: builds Cell Ranger references in `data/cellranger_refs/<genome>/` from
  the same GENCODE M37 / v50 FASTA and GTF as the bulk references (gene IDs
  match across modalities; biotypes filtered with `cellranger mkgtf` as in 10x's
  builds; readthrough-transcript removal from 10x's 2024-A build was not
  replicated). Extracts the 10x barcode lists (3' v4 `3M-3pgex-may-2023`, v3
  `3M-february-2018`, v2 `737K-august-2016`, multiome `737K-arc-v1`) to
  `data/cellranger_refs/barcodes/`.
  Resources raised to 16 CPUs / 64G / 12 h on `medium`.
- **03**: classifies each dataset by matching the first 16 bp of every read file
  of one RNA-Seq run against the barcode lists: >= 50% match is 10x (ARC list:
  multiome, else sc), < 5% is bulk, anything between fails. A bulk call fails if
  SRA's `librarysource` says single cell (unsupported library type). Datasets
  without FASTQs (BAM-only on SRA, e.g. PRJNA1266076) become `no_fastq`. Writes
  `<ID>_data_type.txt`; for sc datasets creates `cellranger_fastqs/<sample>/`
  symlinks named `<sample>_S1_L00N_R{1,2}_001.fastq.gz` (runs of one GSM become
  lanes). Tested on synthetic data: bulk, 10x v3 with 150 bp R1, multiome,
  BAM-only, Smart-seq-like, swapped R1/R2 and ambiguous cases.
- **04**: sc datasets run `cellranger count` per sample (`--include-introns=true`,
  `--create-bam=false`, `--nosecondary`) into `data/cellranger/<ID>/<sample>/`; bulk
  datasets run nf-core/rnaseq unchanged; other types exit 0.
- **05**: transforms metadata for bulk and sc datasets only.
- **06**: also compiles Cell Ranger `metrics_summary.csv` files into
  `results/cellranger/cellranger_summary.csv` (new
  `src/06_compile_cellranger_metrics.py`).
- Array ranges are `0-31` in every array script. Verifications for 02, 04 and 06
  were extended; their `.out` baselines must be regenerated.
- Renamed (with `git mv`) the scripts whose names no longer described them, and
  their matching verification scripts and `.out` baselines (including
  `verifications/lasseignelab/`):
  `02_ref_genome_download` -> `02_prepare_references`,
  `03_generate_nfcore_rnaseq_samplesheets` -> `03_classify_and_prepare_inputs`,
  `04_run_nfcore_rnaseq` -> `04_align_datasets`,
  `06_compile_multiqc_metrics.sh` -> `06_compile_qc_metrics.sh` (the Python
  script `06_compile_multiqc_metrics.py` keeps its name; it still only compiles
  MultiQC). The Nextflow work directory in step 04 is still
  `work/04_run_nfcore_rnaseq/`, since it holds nf-core/rnaseq files only.

Why the classifier uses barcodes: on the current data, SRA labels PRJNA691211 and
PRJNA771425 (both 10x 3' v3) as plain `TRANSCRIPTOMIC`, and PRJNA984748 and
PRJNA1266149 (10x) have 101/150 bp R1, so neither the metadata nor a read-length
cutoff classifies all datasets correctly.

Follow-up: run on Cheaha and confirm the barcode match rates separate
PRJNA1117459 (expected ARC) from the v3 datasets; confirm PRJNA984748 is 10x
(GEO does not name the platform). Cell Ranger runs from
`docker.io/etycksen/cellranger:10.1.0` (chosen over `nfcore/cellranger`, whose
newest tag, 7.2.0, is from 2024); `11.0.0` is also published there. `config/environments/lasseignelab.sh` does not yet link
`data/cellranger` or `data/cellranger_refs` to lab storage. README input-data table does not list the
single-cell datasets yet.

## 2026-08-27

### Fix PRJNA428970 metadata transformation

Mapped the normalized literal genotype value `"Not applicable"` through to the
`underlying_variant` output, preventing five PRJNA428970 cell-culture samples
from being incorrectly flagged as unmapped. Also fixed `.parse_age_days` to map
regex matches back to their original vector positions, avoiding replacement
length warnings and incorrect ages when some rows have nonmatching values. The
age range bounds now also preserve `"Not applicable"` when that is the
normalized raw age, rather than incorrectly labeling those bounds as
`"Not provided"`. Regenerated the tracked PRJNA428970 transformed TSV and its
verification checksum with the corrected values. No follow-up work is required.

### Align missing-attribute tests with intentional empty-string representation

Updated the `.parse_biosample_xml` missing-attribute test to expect empty
strings rather than R `NA` values. The implementation intentionally uses empty
strings for absent attributes so they remain distinct from literal `"NA"` values
received from NCBI. No production code changed and no follow-up work is required.

## 2026-08-26

### Fix MegaLinter linting errors across all linter categories

Ran `mega` locally and fixed all 46 reported errors:

- **bash-exec**: `chmod +x` on 17 shell scripts missing the executable bit
  (all `src/*.sh`, `verifications/*.sh`, `config/*.sh`, `.caprc`).
- **shfmt**: Reformatted all shell scripts with `shfmt -i 0 -bn -ci -sr`
  (tabs, no trailing whitespace, no space before `"` in redirections/herestrings).
- **black**: Reformatted `src/06_compile_multiqc_metrics.py` and
  `src/compare_csvs.py` to match black's formatting rules.
- **isort**: Fixed import ordering in both Python files (stdlib before
  third-party, blank line between groups).
- **markdownlint**: Added `.markdownlint.json` disabling MD003 (heading style),
  MD013 (line length), MD025 (single h1), and MD036 (emphasis-as-heading)
  since the project uses ATX headings, long table rows, and emphasis titles.
  Fixed blank-line issues around headings in `DEVELOPMENT.md` and `README.md`.

### Preserve literal "NA" strings from NCBI in metadata pipeline

Three changes ensure that the literal string `"NA"` (returned by NCBI for
missing attributes on some samples, e.g. cell cultures) is distinguished from
R's `NA` (true missing data):

1. `src/functions/get_bioproject_metadata.R` — `.fetch_biosample_attributes`
   now fills missing columns with `""` instead of `NA_character_`.
   `.parse_biosample_xml` now returns `""` for absent attributes instead of
   `NA_character_`.
2. `src/functions/get_bioproject_metadata.R` — `.write_metadata_tsv` now
   passes `na = ""` to `write.table` so R's `NA` is written as an empty
   field, not the literal string `"NA"`.
3. `src/05_transform_metadata.R` — After column-name lowercasing, replaces
   any literal `"NA"` string with `"Not applicable"` (does not affect R's `NA`
   since `==` returns `NA`, not `TRUE`, for the missing value).

Follow-up: the existing raw metadata TSVs in `data/raw-data/` were generated
before fix #2 and still contain literal `"NA"` strings for truly missing
fields. They should be regenerated with the updated fetch script.

## 2026-08-20

### Add overwrite option to step 05 transform script

Added a `OVERWRITE` environment variable check to `src/05_transform_metadata.sh`.
When `OVERWRITE=1` is set, the script will re-transform metadata even if the
output file already exists. Without it, the existing skip-if-exists behavior is
preserved.

## 2026-08-19

### Use a named constant for the not-provided sentinel (`418aa8a`)

`src/05_transform_metadata.R` previously wrote two distinct sentinel strings
into its output: `"NP"` for values the depositor did not provide, and `"NA"`
for values that were not applicable. Both are now a single `not_provided`
constant set to `"Not provided"`.

- Added `not_provided <- "Not provided"` in a new Constants section.
- Replaced all 12 `"NP"` output sites with the constant.
- Replaced the 4 `"NA"` output sites (the `cystic` and `control` entries in
  `underlying_variant_map`, and the `treatment` / `treatment_group`
  defaults). The `na.strings` argument on line 337 is input parsing, not an
  output sentinel, and was deliberately left as `"NA"`.
- Updated five comments that still documented the old two-sentinel scheme.

Naming note: the constant is `snake_case`, not `SCREAMING_SNAKE_CASE`.
lintr's `object_name_linter` is part of `linters_with_defaults()` and has no
separate convention for constants, so an uppercase name fails CI.

Also added `AGENTS.md`, `CLAUDE.md`, and this file.

Outstanding follow-ups:

- The md5 baselines in `verifications/05_transform_metadata.out` are stale.
  All 14 will mismatch on the next step 5 run because the output values
  changed. Regenerate them after a real run and review the diff.
- Merging `"NA"` into `"Not provided"` is lossy. "Not applicable" (wild-type
  has no causal gene) and "not provided" (depositor omitted the field) are
  now indistinguishable downstream. A comment in the script refers to a
  PostgreSQL consumer outside this repo; confirm it does not rely on the
  distinction.
- `"Not provided"` contains a space. This is TSV-safe given `sep = "\t"` and
  `quote = FALSE`, but any consumer splitting on whitespace will break.
- The transformation was never executed. `Rscript` is not on the Cheaha
  login host and `bin/container/rrc-datahub_0.1.1.sif` was not built, so the
  change is lint-clean and parses but is unverified at runtime.
