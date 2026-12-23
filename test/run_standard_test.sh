#!/usr/bin/env bash
# Standard test: every step from lake preparation to the ISIMIP files for Lake Erken on a short period
# (test/settings_test.yaml), with the calibration also on 2 cores and resumed, then a comparison with
# test/reference/. Earlier results are moved to <data folder>/test/previous/<time>/.
# Usage (inside the container, repository root, data folder at /data or LER_DATA_ROOT set):
#   bash test/run_standard_test.sh [--write]      (--write: store the results as reference)
set -euo pipefail
export LER_SETTINGS=test/settings_test.yaml
# data folder: needs upstream/ISIMIP4_Local_Lakes_ObsData (scripts/03) and test/forcing/ (scripts/04)
root=${LER_DATA_ROOT:-/data}
old="$root/test/previous/$(date +%Y%m%d_%H%M%S)"
for d in prepared runs output cali_check; do
  if [[ -e "$root/test/$d" ]]; then mkdir -p "$old"; mv "$root/test/$d" "$old/"; fi
done
start=$(date +%s)
Rscript scripts/05_prepare_lakes.R
Rscript scripts/06_setup_calibration.R
cal="$root/test/runs/calibration/Erken"; chk="$root/test/cali_check"
runs=$(Rscript -e 'source("R/utils.R"); s = load_settings(); cat(unlist(lapply(s$models, function(m) cal_runs(s, m))))')
for m in $runs; do                                      # models and second rounds (<model>_r2)
  Rscript scripts/07_calibrate.R Erken "$m" 1
  mkdir -p "$chk/serial"; mv "$cal/$m/results" "$chk/serial/$m"
  Rscript scripts/07_calibrate.R Erken "$m" 2          # all sets again, on 2 cores
  Rscript test/compare_parallel.R "$chk/serial/$m" "$cal/$m/results"
  # resume: without its last result file, 07 runs only that batch again
  mkdir -p "$chk/removed/$m"; last=$(ls "$cal/$m/results"/batch_*.csv | tail -n 1)
  mv "$last" "$chk/removed/$m/"
  Rscript scripts/07_calibrate.R Erken "$m" 1
  Rscript test/compare_parallel.R "$chk/serial/$m" "$cal/$m/results"
  # resume inside a batch: only the first run (p03) of the last batch saved; 07 runs the other
  mkdir "${last%.csv}.part"; head -n 2 "$last" > "${last%.csv}.part/p03.csv"; rm "$last"
  Rscript scripts/07_calibrate.R Erken "$m" 1 | grep "1 runs of these saved before"
  Rscript test/compare_parallel.R "$chk/serial/$m" "$cal/$m/results"
done
Rscript scripts/08_best_parameters.R
Rscript scripts/09_run_production.R Erken
Rscript scripts/10_write_isimip.R
Rscript scripts/11_check_outputs.R
Rscript test/compare_reference.R "$@"
echo "standard test finished in $(( $(date +%s) - start )) s"
