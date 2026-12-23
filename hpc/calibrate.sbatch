#!/bin/bash
#SBATCH --job-name=ler-cal
#SBATCH --time=24:00:00
#SBATCH --cpus-per-task=16
#SBATCH --mem=40G
#SBATCH --output=logs/%x_%A_%a.out
# Calibration, one array task per line "<lake> <run>" of hpc/calibration_tasks.txt;
# submitted by hpc/submit_calibration.sh
set -euo pipefail
read -r lake run < <(sed -n "${SLURM_ARRAY_TASK_ID}p" hpc/calibration_tasks.txt) ||
  { echo "no line $SLURM_ARRAY_TASK_ID in hpc/calibration_tasks.txt" >&2; exit 1; }
source hpc/task_lock.sh
take_lock "calibrate_${lake}_${run}"
bash hpc/run_in_container.sh Rscript scripts/07_calibrate.R "$lake" "$run" "$SLURM_CPUS_PER_TASK"
