# Run the parameter sets of one calibration folder (06) in batches and score each run against
# the observations; results in <folder>/results/batch_NNNN.csv. Runs done before are kept.
# Usage: Rscript scripts/07_calibrate.R <lake> <run> [cores]
#   <run>: a model, or <model>_r2 for its second round
source("R/utils.R")
source("R/ler.R")
source("R/calibration.R")
source("R/model_output.R")
args = commandArgs(trailingOnly = TRUE)
if (length(args) < 2) stop("Usage: Rscript scripts/07_calibrate.R <lake> <run> [cores]")
lake = args[1]; run = args[2]; model = run_model_of(run)
cores = if (length(args) > 2) as.integer(args[3]) else 1L
s = load_settings()
dir = cal_folder(s, lake, run)
pr = cal_folder_problem(dir, s, run)
if (!is.null(pr)) stop(lake, " ", run, ": ", pr, " (scripts/06_setup_calibration.R --force --runs=", run, " ", lake, ")")
dir = normalizePath(dir)
ref = cal_reference(dir, s)
obs = ref$obs[, .(date = as.Date(substr(datetime, 1, 10)), Depth_meter, Water_Temperature_celsius)]
pars = calibration_parameters(dir, model)
met = read_model_met(dir, model)
part_dir = function(b) sub("[.]csv$", ".part", ref$files[b])          # results of an unfinished batch, one file per run
saved_runs = function(b) rbindlist(lapply(ref$batches[[b]], function(id) read_result(file.path(part_dir(b), paste0(id, ".csv")), id, ref)))

# Run and score one parameter set in the work folder
run_set = function(id, work, limit) {
  apply_parameters(work, model, ref$params[par_id == id], pars, met)
  r = run_model(work, model, timeout = limit)
  r$st = fit_stats(NA, NA)
  if (r$status == "ok") r[c("st", "status", "message")] = score_run(work, model, obs)
  if (!r$status %in% c("ok", "sediment")) check_disk(work)       # not counted if the disk is full
  r
}

# Run the sets of batch b in a work copy of the folder and write its result file
run_batch = function(b) {
  setDTthreads(1)
  work = file.path(tempdir(), sprintf("cal_%s_%s_%04d", lake, run, b))
  on.exit(unlink(work, recursive = TRUE))
  dir.create(work)
  copy_file(file.path(dir, c("LakeEnsemblR.yaml", model)), work)
  dir.create(part_dir(b), recursive = TRUE, showWarnings = FALSE)
  x = saved_runs(b)
  for (id in setdiff(ref$batches[[b]], x$par_id)) {
    # time limit: 10 times the first scored run, at least 10 min
    first = c(x$seconds[x$status %in% c("ok", "sediment")], NA)[1]
    limit = if (is.na(first)) s$calibration$first_run_timeout else max(600, 10 * first)
    r = run_set(id, work, limit)
    if (!r$status %in% c("ok", "sediment")) r = run_set(id, work, limit)      # a failed run: once more
    row = data.table(lake_folder = lake, run = run, batch = b, par_id = id, folder_md5 = ref$folder_md5, status = r$status,
                     exit = r$exit, seconds = r$seconds, t(r$st), n_obs = nrow(obs), message = r$message)
    write_table(row, file.path(part_dir(b), paste0(id, ".csv")))
    x = rbind(x, row)
  }
  write_table(x[match(ref$batches[[b]], par_id)], ref$files[b])
  unlink(part_dir(b), recursive = TRUE)
}

todo = open_batches(ref)
n_saved = sum(vapply(todo, function(b) nrow(saved_runs(b)), 0L))
log_msg(lake, run, ":", nrow(ref$params), "parameter sets in", length(ref$batches), "batches,", length(todo), "to run on", cores, "core(s)",
        if (n_saved) sprintf("(%d runs of these saved before)", n_saved))
invisible(parallel::mclapply(todo, function(b) try(run_batch(b)), mc.cores = cores, mc.preschedule = FALSE))
open = open_batches(ref)
status = factor(unlist(lapply(setdiff(seq_along(ref$batches), open), function(b) read_batch(ref, b)$status)))
log_msg(lake, run, ":", length(ref$batches) - length(open), "of", length(ref$batches), "batches done; runs:",
        paste(names(table(status)), table(status), collapse = ", "))
if (length(open)) { log_msg(lake, run, ": batches not done:", paste(open, collapse = " "), "(submit the task again)"); quit(status = 1) }
