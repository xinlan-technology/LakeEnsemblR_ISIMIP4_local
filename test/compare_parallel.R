# Stop unless two calibration result folders hold the same sets with the same results, all ok
# (e.g. of 1 and 2 cores, or of a run and a resumed one); only run times may differ.
# Usage: Rscript test/compare_parallel.R <results folder A> <results folder B>
source("R/utils.R")
read_results = function(d) rbindlist(lapply(list.files(d, "^batch_[0-9]{4}[.]csv$", full.names = TRUE), fread))[, !"seconds"]
args = commandArgs(trailingOnly = TRUE)
a = read_results(args[1]); b = read_results(args[2])
if (!isTRUE(all.equal(a, b, tolerance = 1e-12)) || !all(a$status == "ok")) stop(args[1], " and ", args[2], " differ")
cat(args[1], "and", args[2], ":", nrow(a), "sets, same results\n")
