# Pick the set with the lowest RMSE per lake and model from complete calibrations; writes
# best_parameters.csv, flake_candidates.csv (FLake's best sets by rank) and calibration_scores.csv.
# Usage: Rscript scripts/08_best_parameters.R [lake ...]
source("R/utils.R")
source("R/calibration.R")
s = load_settings()
out = file.path(s$paths$output, "calibration")
dir.create(out, recursive = TRUE, showWarnings = FALSE)
lakes = lakes_from_args(s)
sets = list(); scores = list(); failed = character()
for (lake in lakes) for (m in submitted_models(s, lake)) tryCatch({
  key = paste(lake, m)
  cal = read_calibration(s, lake, m); r = cal$runs
  sets[[key]] = calibrated_sets(s, lake, m, cal)
  ok = rank_results(r); b = ok[1]
  round_rmse = function(k) c(ok[round == k, rmse], NA)[1]
  scores[[key]] = data.table(lake_folder = lake, model = m, b[, .(round, par_id, rmse, bias, mae, nse, r, n, n_obs)],
                             rmse_round1 = round_rmse(1), rmse_round2 = round_rmse(2), runs = nrow(r), runs_ok = sum(r$status == "ok"),
                             runs_failed = sum(r$status == "failed"), runs_timeout = sum(r$status == "timeout"),
                             runs_sediment = sum(r$status == "sediment"), runs_other = sum(r$status %in% c("no output", "read error")),
                             runs_fewer_obs = sum(r$status == "ok") - nrow(ok))
}, error = function(e) { log_msg(lake, conditionMessage(e)); failed <<- c(failed, key) })

# Write a table, keeping the rows of the lakes not in this call
merge_write = function(x, file) {
  if (file.exists(file)) x = rbind(fread(file)[!lake_folder %in% lakes], x)
  if (NROW(x)) write_table(x[order(lake_folder, model)], file) else unlink(file)
}
sets = rbindlist(sets); found = nrow(sets) > 0
merge_write(if (found) sets[rank == 1, .(lake_folder, model, parameter, value, time_step, setup, round, par_id)], file.path(out, "best_parameters.csv"))
merge_write(if (found) sets[model == "FLake", .(lake_folder, model, rank, round, par_id, rmse = rmse_cal, n, parameter, value, time_step, setup)],
            file.path(out, "flake_candidates.csv"))
merge_write(rbindlist(scores), file.path(out, "calibration_scores.csv"))
log_msg(length(scores), "lake-model results written to", out)
if (length(failed)) { log_msg("no result for:", paste(failed, collapse = ", ")); quit(status = 1) }
