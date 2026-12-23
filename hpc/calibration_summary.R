# Best set and number of runs by status of each lake and model (calibration_scores.csv of 08),
# with notes on what to look at, and the messages of the failed runs; exit status 1 if a result is missing.
# Usage, after 08: Rscript hpc/calibration_summary.R [lake ...]   (default: every lake of the settings)
source("R/utils.R")
source("R/calibration.R")
s = load_settings()
want = rbindlist(lapply(lakes_from_args(s), function(l) data.table(lake_folder = l, model = submitted_models(s, l))))
x = fread(file.path(s$paths$output, "calibration", "calibration_scores.csv"))[want, on = .(lake_folder, model)]
note = function(cond, text) ifelse(cond %in% TRUE, text, "")
x[, note := sub(",$", "", trimws(paste(note(is.na(rmse), "NO RESULT"), note(runs_ok < 0.5 * runs, "fewer than half of the runs ok,"),
                                       note(runs_timeout > 0, "timeouts,"), note(runs_other > 0, "no output or read errors,"),
                                       note(rmse > 3, "RMSE above 3 K"))))]
options(width = 200, datatable.print.nrows = 10000)
print(x[, .(lake_folder, model, round, par_id, rmse = round(rmse, 3), runs, ok = runs_ok, failed = runs_failed, timeout = runs_timeout,
            sediment = runs_sediment, other = runs_other, fewer_obs = runs_fewer_obs, note)])
# messages of the failed runs, without numbers
bad = rbindlist(Map(function(l, m) read_calibration(s, l, m)$runs[!status %in% c("ok", "sediment"), .(lake_folder, run, status, message)],
                    x[!is.na(rmse), lake_folder], x[!is.na(rmse), model]))
if (nrow(bad)) print(bad[, .N, by = .(lake_folder, run, status, message = substr(gsub("[0-9][0-9.]*", "#", message), 1, 120))])
missing = sum(is.na(x$rmse))
cat(uniqueN(x$lake_folder), "lakes,", nrow(x), "lake-model pairs:", missing, "without a result,", sum(nzchar(x$note)), "with a note,", nrow(bad), "failed runs\n")
if (missing) quit(status = 1)
