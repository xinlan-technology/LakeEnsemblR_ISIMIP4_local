#!/bin/bash
# Submit the calibration tasks that are not complete as one Slurm array; stopped tasks go on.
# Usage (repository root, SIF and DATA set): bash hpc/submit_calibration.sh [lake ...]   (default: all)
set -euo pipefail
queued=$(squeue --noheader --user="$(id -u)" --name=ler-cal)
if [[ -n "$queued" ]]; then
  echo "calibration tasks are still in the queue; run this again when they have ended" >&2; exit 1
fi
if ! todo=$(bash hpc/run_in_container.sh Rscript hpc/unfinished_tasks.R "$@"); then
  echo "nothing submitted: fix what is named above first" >&2; exit 1
fi
if [[ -z "$todo" ]]; then echo "all calibration tasks complete"; exit 0; fi
sbatch --array="$todo" hpc/calibrate.sbatch
