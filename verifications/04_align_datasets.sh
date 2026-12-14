#!/bin/bash

cap_verify_append "##### nf-core/rnaseq pipeline files #####"
cap_verify_append "$(tree data/nfcore_rnaseq/ \
  -I "pipeline_info|fastqc|fq_lint|multiqc_report_plots|multiqc_report_data|index|rsem|dupradar|featurecounts|qualimap|rseqc|samtools_stats|picard_metrics|log|stringtie|trimgalore" \
  -P "*.tsv|*.rds|*.RData|*.sf|*.json|*.bam|*.bai|*.gtf|*.fa|*.txt|*.html")"
cap_verify_append "##### Dataset classification (step 03) #####"
cap_verify_append "$(grep -H "^data_type=" data/raw-data/*/*_data_type.txt)"
cap_verify_append "##### Cell Ranger files #####"
cap_verify_append "$(tree data/cellranger/ -P "metrics_summary.csv|*.h5|web_summary.html" -I "SC_RNA_COUNTER_CS|analysis|raw_feature_bc_matrix|filtered_feature_bc_matrix")"
