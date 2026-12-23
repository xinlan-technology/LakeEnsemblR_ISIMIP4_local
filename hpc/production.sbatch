#!/bin/bash
#SBATCH --job-name=ler-prod
#SBATCH --time=24:00:00
#SBATCH --cpus-per-task=1
#SBATCH --mem=16G
#SBATCH --output=logs/%x_%A_%a.out
# Production run 1881-2025, one array task per line "<lake> <model>" of hpc/production_tasks.txt.
# Uses the best sets of the calibration, or best_parameters of settings.yaml.
# Usage (repository root):
#   SIF=... DATA=... sbatch --array=1-$(wc -l < hpc/production_tasks.txt) hpc/production.sbatch
set -euo pipefail
read -r lake model < <(sed -n "${SLURM_ARRAY_TASK_ID}p" hpc/production_tasks.txt) ||
  { echo "no line $SLURM_ARRAY_TASK_ID in hpc/production_tasks.txt" >&2; exit 1; }
source hpc/task_lock.sh
take_lock "production_${lake}_${model}"
bash hpc/run_in_container.sh Rscript scripts/09_run_production.R "$lake" "$model"
