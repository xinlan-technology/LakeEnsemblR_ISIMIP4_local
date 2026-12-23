#!/bin/bash
# Run a command in the container (apptainer or singularity): data folder at /data, repository at /work.
# Usage:
#   SIF=/path/ler-isimip4_0.6.sif DATA=/path/data bash hpc/run_in_container.sh Rscript scripts/05_prepare_lakes.R
set -euo pipefail
: "${SIF:?set SIF to the container image}" "${DATA:?set DATA to the data folder}"
# temporary folder: LER_TMP, else TMPDIR
tmp=${LER_TMP:-${TMPDIR:-/tmp}}
mkdir -p "$tmp"
# one thread per process; HDF5 file locking off
env=("TMPDIR=$tmp" OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1 HDF5_USE_FILE_LOCKING=FALSE)
# passed on if set, as paths in the container (e.g. LER_SETTINGS=test/settings_test.yaml)
for v in LER_SETTINGS LER_DATA_ROOT; do [[ -n "${!v:-}" ]] && env+=("$v=${!v}"); done
for v in "${env[@]}"; do
  export "SINGULARITYENV_$v" "APPTAINERENV_$v"
done
run=$(command -v apptainer || command -v singularity || true)
[[ -n "$run" ]] || { echo "neither apptainer nor singularity found: load its module first" >&2; exit 1; }
exec "$run" exec --cleanenv --bind "$DATA":/data --bind "$PWD":/work --bind "$tmp" --pwd /work "$SIF" "$@"
