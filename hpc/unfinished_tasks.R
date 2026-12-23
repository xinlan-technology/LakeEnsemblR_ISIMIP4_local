# Line numbers of hpc/calibration_tasks.txt whose calibration is not complete, for
# hpc/submit_calibration.sh; exit status 1 if a calibration folder must be set up first.
# Usage: Rscript hpc/unfinished_tasks.R [lake ...]   (default: every lake of the settings)
source("R/utils.R")
source("R/calibration.R")
s = load_settings()
tasks = readLines("hpc/calibration_tasks.txt")
if (!identical(tasks, hpc_tasks(s)$calibration)) stop("hpc/calibration_tasks.txt is not the task list of these settings: run hpc/make_tasks.R")
todo = integer(); ready = TRUE
for (i in which(sub(" .*", "", tasks) %in% lakes_from_args(s))) {
  lake = sub(" .*", "", tasks[i]); run = sub(".* ", "", tasks[i])
  dir = cal_folder(s, lake, run)
  pr = cal_folder_problem(dir, s, run)
  if (!is.null(pr)) {
    message(tasks[i], ": ", pr, " (scripts/06_setup_calibration.R --force --runs=", run, " ", lake, ")")
    ready = FALSE
  } else if (length(open_batches(cal_reference(dir, s)))) todo = c(todo, i)
}
message(length(todo), " calibration tasks not complete")
cat(paste(todo, collapse = ","))
if (!ready) quit(status = 1)
