#!/bin/bash
#SBATCH --job-name=ler-isimip
#SBATCH --time=08:00:00
#SBATCH --cpus-per-task=1
#SBATCH --mem=16G
#SBATCH --output=logs/%x_%A_%a.out
# ISIMIP files and scores, one array task per lake of hpc/isimip_tasks.txt,
# after the production runs of all models of the lake.
# Usage (repository root):
#   SIF=... DATA=... sbatch --array=1-$(wc -l < hpc/isimip_tasks.txt) hpc/write_isimip.sbatch
set -euo pipefail
lake=$(sed -n "${SLURM_ARRAY_TASK_ID}p" hpc/isimip_tasks.txt)
[[ -n "$lake" ]] || { echo "no line $SLURM_ARRAY_TASK_ID in hpc/isimip_tasks.txt" >&2; exit 1; }
source hpc/task_lock.sh
take_lock "isimip_${lake}"
bash hpc/run_in_container.sh Rscript scripts/10_write_isimip.R "$lake"
