#!/usr/bin/env python3
"""
Cell Ranger metrics compilation
Author: Tabea M. Soelter, with AI assistance from Claude (Anthropic)
Date: December 14th, 2026

Compiles the Cell Ranger metrics_summary.csv of every single-cell sample into
one CSV with one row per sample (columns: dataset, sample, then every Cell
Ranger metric). Counts are written as numbers and percentages as numbers from
0 to 100, with " (%)" appended to the column name. Script expects
data/cellranger/<dataset>/<sample>/outs/metrics_summary.csv.
"""

import argparse
import sys
from pathlib import Path

import pandas as pd


def main():
    """
    Parse arguments, compile Cell Ranger metrics across samples, and write CSV.
    """
    parser = argparse.ArgumentParser(
        description="Compile Cell Ranger metrics across single-cell datasets."
    )
    parser.add_argument(
        "--data-path",
        required=True,
        metavar="DIR",
        help="Root directory containing one subdirectory per dataset "
        "(i.e. $CAP_DATA_PATH/cellranger).",
    )
    parser.add_argument(
        "--datasets-file",
        required=True,
        metavar="FILE",
        help="CSV or text file of dataset names (one per line, first column "
        "used). Lines starting with '#' and blank lines are ignored.",
    )
    parser.add_argument(
        "--output",
        default="cellranger_summary.csv",
        help="Output CSV file path (default: cellranger_summary.csv).",
    )
    args = parser.parse_args()

    rows = []
    for dataset in parse_datasets_file(args.datasets_file):
        dataset_dir = Path(args.data_path) / dataset
        if not dataset_dir.is_dir():
            continue
        for metrics_file in sorted(dataset_dir.glob("*/outs/metrics_summary.csv")):
            sample = metrics_file.parent.parent.name
            print(f"Reading {dataset}/{sample} ...")
            rows.append(read_metrics(metrics_file, dataset, sample))

    if not rows:
        print("ERROR: no Cell Ranger metrics_summary.csv files found.", file=sys.stderr)
        sys.exit(1)

    summary = pd.DataFrame(rows)
    summary.to_csv(args.output, index=False)
    print(f"Wrote {len(summary)} sample(s) to {args.output}")


def parse_datasets_file(path):
    """
    Return dataset names from the first column of a CSV or text file.
    """
    names = []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            names.append(line.split(",")[0].strip())
    return names


def read_metrics(metrics_file, dataset, sample):
    """
    Read one metrics_summary.csv into a dict of numeric values.
    """
    metrics = pd.read_csv(metrics_file, dtype=str).iloc[0]
    row = {"dataset": dataset, "sample": sample}
    for name, value in metrics.items():
        value = value.strip()
        if value.endswith("%"):
            row[f"{name} (%)"] = to_number(value.rstrip("%"))
        else:
            row[name] = to_number(value)
    return row


def to_number(value):
    """
    Convert a Cell Ranger metric string such as '1,234' or '95.2' to a float.
    """
    try:
        return float(value.replace(",", ""))
    except ValueError:
        return value


if __name__ == "__main__":
    main()
