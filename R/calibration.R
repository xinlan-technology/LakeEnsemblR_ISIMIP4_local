# Calibration folders <runs>/calibration/<lake>/<run>/: fingerprint, results and best sets

# Fingerprint of a calibration folder: settings, inputs, image and the md5 of its files
cal_fingerprint = function(s, run, dir) {
  lake = basename(dirname(dir)); m = run_model_of(run)
  f = setdiff(list.files(dir, recursive = TRUE), "fingerprint.json")
  f = f[!grepl(paste0("^(results|", m, "/output)/"), f)]
  c(list(run = run, settings = c(s$calibration[c("n_samples", "batch_size", "kw_multipliers", "first_run_timeout")],
                                 list(seed = run_seed(s, run), fixed = if (grepl("_r2$", run)) s$calibration$extra_rounds[[m]]))),
    base_fingerprint(s, lake, m, c("hypsograph.csv", "obs_wtemp.csv", "init_temp_prof_cal.csv"), as.Date(setup_row(s, lake)$sim_start_cal)),
    list(files = setNames(as.list(unname(tools::md5sum(file.path(dir, f)))), f)))
}
# Why a calibration folder is not that of the current settings, inputs and image, or NULL
cal_folder_problem = function(dir, s, run) {
  f = file.path(dir, "fingerprint.json")
  if (!file.exists(f)) return("not set up")
  d = fp_changes(cal_fingerprint(s, run, dir), f)
  if (length(d)) paste("changed since it was set up:", paste(head(d, 10), collapse = ", "))
}

# Columns of the result files (folder_md5: md5 of the folder's fingerprint)
RESULT_COLUMNS = c("lake_folder", "run", "batch", "par_id", "folder_md5", "status", "exit", "seconds",
                   "rmse", "bias", "mae", "nse", "r", "n", "n_obs", "message")
RUN_STATUS = c("ok", "sediment", "failed", "timeout", "no output", "read error")
# Rows of result file f, or NULL if it is missing, damaged or not that of the parameter sets 'ids'
# of the calibration folder 'ref'
read_result = function(f, ids, ref) tryCatch(suppressWarnings({
  x = fread(file = f, colClasses = list(character = c("par_id", "folder_md5", "message")))
  for (k in RESULT_COLUMNS[8:15]) set(x, j = k, value = as.numeric(x[[k]]))      # seconds to n_obs
  N = nrow(ref$obs)
  if (identical(names(x), RESULT_COLUMNS) && identical(x$par_id, ids) &&
      all(x$folder_md5 == ref$folder_md5, x$status %in% RUN_STATUS, x$seconds < 1e7, x$n_obs == N) &&
      x[status == "ok", all(is.finite(rmse), mae >= 0, rmse >= 0.999 * mae, n %in% seq_len(N))]) x
}), error = function(e) NULL)
# Parameter sets, observations and batches of a calibration folder
cal_reference = function(dir, s) {
  params = fread(file.path(dir, "params.csv"), colClasses = list(character = "par_id"))
  batches = split(params$par_id, ceiling(seq_len(nrow(params)) / s$calibration$batch_size))
  list(params = params, obs = fread(file.path(dir, "obs_wtemp.csv"), colClasses = list(character = "datetime")),
       folder_md5 = md5_files(file.path(dir, "fingerprint.json"))[[1]], batches = batches,
       files = file.path(dir, "results", sprintf("batch_%04d.csv", seq_along(batches))))
}
# Results of batch b, or NULL
read_batch = function(ref, b) read_result(ref$files[b], ref$batches[[b]], ref)
# Batches without results
open_batches = function(ref) which(vapply(seq_along(ref$batches), function(b) is.null(read_batch(ref, b)), TRUE))

# Complete calibration of a lake and model: runs (results of all rounds), rounds (one row per
# round) and params (parameter sets of each round)
read_calibration = function(s, lake, m) {
  runs = cal_runs(s, m)
  x = lapply(seq_along(runs), function(k) {
    dir = cal_folder(s, lake, runs[k])
    pr = cal_folder_problem(dir, s, runs[k])
    if (!is.null(pr)) stop(runs[k], ": ", pr)
    ref = cal_reference(dir, s)
    n = length(open_batches(ref))
    if (n) stop(runs[k], ": ", n, " of ", length(ref$batches), " batches not done (07_calibrate.R)")
    r = rbindlist(lapply(seq_along(ref$batches), function(b) read_batch(ref, b)))
    list(runs = r[, round := k], params = ref$params,
         round = data.table(folder_md5 = ref$folder_md5, results_md5 = md5_table(r[, !"seconds"]),
                            obs_md5 = md5_files(file.path(dir, "obs_wtemp.csv"))[[1]], n_sets = nrow(r), seed = run_seed(s, runs[k]),
                            first = substr(min(ref$obs$datetime), 1, 10), last = substr(max(ref$obs$datetime), 1, 10)))
  })
  list(runs = rbindlist(lapply(x, `[[`, "runs")), rounds = rbindlist(lapply(x, `[[`, "round")), params = lapply(x, `[[`, "params"))
}

# Runs that can be picked, best first: status ok, n at least 98% of the largest n,
# ordered by RMSE, round and set id
rank_results = function(r) {
  ok = r[status == "ok"]
  if (!nrow(ok)) return(ok)
  ok[n >= 0.98 * max(n)][order(rmse, round, par_id)]
}

# Columns of parameters_used.csv
SET_COLUMNS = c("lake_folder", "model", "parameter", "value", "time_step", "setup", "rank", "round", "par_id", "rmse_cal", "rmse_cal_best",
                "calibration", "calibration_folder_md5", "calibration_results_md5", "calibration_obs_md5", "calibration_n_sets", "calibration_seed")
# Best parameter sets of a calibration (read_calibration), one row per parameter: the set with
# the lowest RMSE, for FLake the FLAKE_MAX_CANDIDATES best ones
calibrated_sets = function(s, lake, m, cal) {
  ok = rank_results(cal$runs)
  if (!nrow(ok)) stop(m, ": no usable calibration run (", paste(unique(cal$runs$status), collapse = ", "), ")")
  rd = cal$rounds
  # sentence for the ISIMIP files and the score file
  fixed = s$calibration$extra_rounds[[m]]
  text = sprintf("calibrated parameters (Latin hypercube of %d sets%s; lowest RMSE against the observations %s to %s", rd$n_sets[1],
                 if (nrow(rd) > 1) sprintf(", and a second round of %d sets with %s fixed, as ISIMIP3_LER", rd$n_sets[2],
                                           paste(names(fixed), unlist(fixed), sep = " = ", collapse = ", ")) else "", rd$first[1], rd$last[1])
  all_rounds = function(col) paste(unique(rd[[col]]), collapse = ";")
  rbindlist(lapply(seq_len(min(nrow(ok), if (m == "FLake") FLAKE_MAX_CANDIDATES else 1L)), function(k) {
    b = ok[k]
    p = cal$params[[b$round]]; p = p[match(b$par_id, p$par_id), !"par_id"]
    p = rbind(data.table(parameter = names(p), value = unlist(p)), fixed_parameters(s, cal_runs(s, m)[b$round]))
    data.table(lake_folder = lake, model = m, p, time_step = settings_time_step(s, m), setup = model_setup(m), rank = k,
               round = b$round, par_id = b$par_id, rmse_cal = b$rmse, rmse_cal_best = ok$rmse[1], n = b$n,
               calibration = paste0(text, if (k > 1) sprintf(" among the sets whose production run passed FLake's sediment check: set ranked %d, RMSE %.3f K, best RMSE %.3f K",
                                                              k, b$rmse, ok$rmse[1]), ")"),
               calibration_folder_md5 = all_rounds("folder_md5"), calibration_results_md5 = all_rounds("results_md5"),
               calibration_obs_md5 = all_rounds("obs_md5"), calibration_n_sets = paste(rd$n_sets, collapse = ";"),
               calibration_seed = all_rounds("seed"))
  }))
}
