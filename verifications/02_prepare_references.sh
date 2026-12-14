#!/bin/bash

cap_verify_md5 "data/GRCm39_M37" --ignore=*README*
cap_verify_md5 "data/GRCh38_v50" --ignore=*README*
cap_verify_md5 "data/cellranger_refs/barcodes"
cap_verify_append "##### Cell Ranger references #####"
cap_verify_append "$(ls data/cellranger_refs/GRCm39_M37 data/cellranger_refs/GRCh38_v50)"
