# Set up the calibration folders <runs>/calibration/<lake>/<run>/ (run: model, or <model>_r2
# for a second round): LakeEnsemblR set-up, Latin hypercube params.csv, fingerprint.json.
# Folders with results of these settings are kept.
# Usage: Rscript scripts/06_setup_calibration.R [--force] [--runs=<run>,...] [lake ...]
#   --force: replace folders with results of other settings; --runs: only these runs
source("R/utils.R")
source("R/lake_inputs.R")
source("R/ler.R")
source("R/calibration.R")
s = load_settings()
args = commandArgs(trailingOnly = TRUE)
force = "--force" %in% args
runs = unlist(lapply(s$models, function(m) cal_runs(s, m)))
only = grep("^--runs=", args, value = TRUE)
if (length(only)) {
  only = unlist(strsplit(sub("^--runs=", "", only), ",", fixed = TRUE))
  if (!length(only) || !all(only %in% runs)) stop("the runs of the settings are ", paste(runs, collapse = ", "))
  runs = intersect(runs, only)
}

setup_calibration = function(lake, run, row, met) {
  dir = cal_folder(s, lake, run); m = run_model_of(run)
  if (length(list.files(file.path(dir, "results"), recursive = TRUE))) {
    pr = cal_folder_problem(dir, s, run)
    if (is.null(pr)) { log_msg(lake, run, ": holds results of these settings, kept"); return() }
    if (!force) stop(run, " holds results of other settings (", pr, "); --force replaces the folder and deletes them")
  }
  fixed = fixed_parameters(s, run)
  setup_ler(dir, s, row, met, as.Date(row$sim_start_cal), as.Date(row$cal_stop), "init_temp_prof_cal.csv", "obs_wtemp.csv", m, fixed)
  if (!is.null(fixed)) {                         # not calibrated in this round
    cfg = file.path(dir, "LakeEnsemblR.yaml")
    lst = read.config(cfg)
    lst[["calibration"]][[m]][fixed$parameter] = NULL
    write_ler_config(lst, cfg)
  }
  write_table(lhc_parameters(calibration_parameters(dir, m), s$calibration$n_samples, run_seed(s, run)), file.path(dir, "params.csv"))
  write_text(fp_json(cal_fingerprint(s, run, dir)), file.path(dir, "fingerprint.json"))
  log_msg(lake, run, ": set up")
}

failed = character()
for (lake in lakes_from_args(s, grep("^--(force$|runs=)", args, value = TRUE, invert = TRUE))) {
  tryCatch({
    check_prepared(s, lake)
    row = setup_row(s, lake)
    met = meteo_ler(lake_forcing(s, row$lake_site, as.Date(row$sim_start_cal), as.Date(row$cal_stop)))
    for (run in runs) if (submitted(lake, run_model_of(run))) setup_calibration(lake, run, row, met)
  }, error = function(e) { log_msg(lake, "FAILED:", conditionMessage(e)); failed <<- c(failed, lake) })
}
if (length(failed)) { log_msg("failed:", paste(failed, collapse = ", ")); quit(status = 1) }
