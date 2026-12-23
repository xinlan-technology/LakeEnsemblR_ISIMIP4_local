# Production run of each model for a lake with the calibrated parameters (spin-up with
# spinclim, then obsclim); if FLake fails the sediment check, the next best set is run.
# Usage: Rscript scripts/09_run_production.R <lake> [model ...]   (default: models in settings)
#        Rscript scripts/09_run_production.R --all                (every lake in the settings)
source("R/utils.R")
source("R/lake_inputs.R")
source("R/ler.R")
source("R/calibration.R")
source("R/model_output.R")
source("R/production.R")
s = load_settings()
args = commandArgs(trailingOnly = TRUE)
if (!length(args)) stop("Usage: Rscript scripts/09_run_production.R <lake> [model ...] | --all")
lakes = if (identical(args, "--all")) lake_table(s)$lake_folder else lakes_from_args(s, args[1])
models = if (length(args) > 1) args[-1] else s$models
if (!all(models %in% s$models)) stop("not a model of the settings: ", paste(setdiff(models, s$models), collapse = ", "))
from = as.Date(sprintf("%d-01-01", s$first_year - s$spinup_years))
to = as.Date(sprintf("%d-01-01", s$last_year + 1L))          # end of the last day

run_production = function(lake, m) {
  dir = prod_folder(s, lake, m)
  row = setup_row(s, lake)
  met = meteo_ler(lake_forcing(s, row$lake_site, from, to))
  sets = production_sets(s, lake, m)
  tried = list()
  for (k in if (is.null(sets)) NA else unique(sets$rank)) {
    set = if (!is.null(sets)) sets[rank == k]
    fp = fp_json(prod_fingerprint(s, lake, m, set))
    setup_ler(dir, s, row, met, from, to, "init_temp_prof_prod.csv", "", m, set)
    log_msg(lake, m, ": running", format(from), "to", format(to - 1), if (!is.na(k)) paste("with set", set$par_id[1], "of round", set$round[1]))
    r = run_model(dir, m)
    if (r$status != "ok") stop(r$status, ": ", r$message)
    out = check_run(read_model(dir, m))
    if (m != "FLake") break
    chk = flake_sediment_check(out$sediment)
    tried[[length(tried) + 1]] = data.table(lake_folder = lake, model = m, rank = k, round = set$round[1], par_id = set$par_id[1], rmse = set$rmse_cal[1],
                                            result = if (chk$ok) "used" else "sediment", years = chk$years, message = chk$message)
    if (chk$ok) break
    log_msg(lake, m, ": fails the sediment check:", chk$message)
  }
  if (length(tried)) {                                       # record of the sets tried
    f = file.path(s$paths$output, "flake_selection", paste0(lake, ".csv"))
    dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
    write_table(rbindlist(tried), f)
    if (!chk$ok) stop("no parameter set passes the sediment check (docs/methods.md, FLake)")
  }
  write_text(fp, file.path(dir, "fingerprint.json"))
  write_table(data.table(lake_folder = lake, model = m, rank = k, seconds = r$seconds,
                         run_id = sprintf("%s_%d", format(Sys.time(), "%Y%m%dT%H%M%SZ"), Sys.getpid())), file.path(dir, "run_info.csv"))
  log_msg(lake, m, ": done in", r$seconds, "s")
}

failed = character()
for (lake in lakes) for (m in intersect(models, submitted_models(s, lake)))
  tryCatch(run_production(lake, m), error = function(e) { log_msg(lake, m, ": FAILED:", conditionMessage(e)); failed <<- c(failed, paste(lake, m)) })
if (length(failed)) { log_msg("failed:", paste(failed, collapse = ", ")); quit(status = 1) }
