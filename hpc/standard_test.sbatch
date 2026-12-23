#!/bin/bash
#SBATCH --job-name=ler-test
#SBATCH --time=04:00:00
#SBATCH --cpus-per-task=2
#SBATCH --mem=8G
#SBATCH --output=logs/%x_%j.out
# Standard test on a compute node; the log must hold "standard test: PASSED".
# Usage (repository root):
#   SIF=... DATA=... sbatch hpc/standard_test.sbatch
set -euo pipefail
source hpc/task_lock.sh
take_lock standard_test
bash hpc/run_in_container.sh bash test/run_standard_test.sh
