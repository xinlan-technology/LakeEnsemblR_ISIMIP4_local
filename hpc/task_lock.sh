# take_lock <name>: one job per task at a time. The lock $DATA/locks/<name>, a link that names the
# job, is removed when the job ends; the lock of a job that was killed is taken over.
take_lock() {
  local lock="${DATA:?set DATA to the data folder}/locks/$1" job state
  mkdir -p "$DATA/locks"
  if ! ln -s "$SLURM_JOB_ID" "$lock" 2> /dev/null; then
    job=$(readlink "$lock") || { echo "cannot write $lock" >&2; exit 1; }
    state=$(squeue --noheader --jobs="$job" 2>&1) || true
    if [[ "$job" != "$SLURM_JOB_ID" && -n "$state" && "$state" != *"Invalid job id"* ]]; then
      echo "$1: locked by job $job ($state); if no job runs this task, remove $lock" >&2; exit 1
    fi
    ln -sfn "$SLURM_JOB_ID" "$lock"
  fi
  trap "rm -f '$lock'" EXIT
}
