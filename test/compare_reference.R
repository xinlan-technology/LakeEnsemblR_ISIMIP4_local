# Compare the standard test results with test/reference/: each table is identical (numbers to 1e-9
# relative), within tolerance (small differences of another processor type) or FAILED.
# Usage: Rscript test/compare_reference.R [--write]      (--write: store the results as reference)
source("R/utils.R")
source("R/isimip_output.R")
s = load_settings(Sys.getenv("LER_SETTINGS", "test/settings_test.yaml"))
ref_dir = "test/reference"
site = setup_row(s, "Erken")$lake_site

# Values of the ISIMIP files of a frequency, daily ones on the first day of each month
isimip_table = function(freq) rbindlist(lapply(s$models, function(m) {
  files = isimip_files(s, m, site); files = files[endsWith(names(files), freq)]
  rbindlist(Map(function(f, var) {
    nc = open.nc(f); on.exit(close.nc(nc))
    date = as.Date("1901-01-01") + var.get.nc(nc, "time"); pick = which(format(date, "%d") == "01")
    x = var.get.nc(nc, file_var(var)); prof = is.matrix(x)
    if (!prof) x = t(x)
    data.table(model = s$model_names[[m]], variable = file_var(var), date = rep(date[pick], each = nrow(x)),
               level = rep(seq_len(nrow(x)) * prof, length(pick)), value = as.vector(x[, pick]))
  }, files, sub(" .*", "", names(files))))
}))
# Tables of this run, without the columns that differ in every run
out = function(...) fread(file.path(s$paths$output, ...))
current = list(best_parameters = out("calibration", "best_parameters.csv"), flake_candidates = out("calibration", "flake_candidates.csv"),
               calibration_scores = out("calibration", "calibration_scores.csv"),
               parameters_used = out("parameters_used.csv")[, !c("calibration_folder_md5", "calibration_results_md5")],
               scores = out("scores", "Erken.csv")[, !"run_id"], summary = out("summary.csv"),
               values = isimip_table("daily"), monthly = isimip_table("monthly")[, !"level"])
# Columns that name the rows of a table
KEYS = c("lake_folder", "model", "rank", "parameter", "file", "variable", "date", "level")

if ("--write" %in% commandArgs(trailingOnly = TRUE)) {
  for (n in names(current)) write_table(current[[n]], file.path(ref_dir, paste0(n, ".csv")))
  pk = c("LakeEnsemblR", "FLakeR", "GLM3r", "GOTMr", "SimstratR", "gotmtools", "rLakeAnalyzer")
  write_text(c(paste("R", getRversion()), paste(pk, vapply(pk, function(p) as.character(packageVersion(p)), "")),
               readLines("/opt/model_binaries.sha256"), paste("patch", list.files("/opt/patches")),
               paste("machine", Sys.info()[["machine"]])), file.path(ref_dir, "README.txt"))
  log_msg("reference written to", ref_dir)
  quit()
}

# Allowed differences: by variable, and by column of the other tables (0: none)
VAR_TOL = c(watertemp = 1e-3, surftemp = 1e-3, bottemp = 1e-3, ice = 1e-3, strat = 1e-3, thermodepth = 1e-3, icethick = 1e-4, momf = 1e-4,
            "sensheatf-total" = 1e-2, latentheatf = 1e-2, swup = 1e-2, lwup = 1e-2, lakeheatf = 1e-2)
# Variables that can switch between two values: 5% in the summary, any difference on up to 2% of the days
SWITCH = c("ice", "strat", "thermodepth")
allowed = function(table, col, var, ref) {
  if (table %in% c("values", "monthly")) return(VAR_TOL[var])
  if (table == "summary") return(if (startsWith(col, "n")) pmax(2, 0.01 * ref) else ifelse(var %in% SWITCH, pmax(0.02, 0.05 * abs(ref)), VAR_TOL[var]))
  if (grepl("^(rmse|bias|mae|sediment_max|surface_max)", col)) 1e-3 else if (col %in% c("nse", "r")) 1e-4 else 0
}

# Result of the comparison of a table with its reference
compare = function(table, new, ref) {
  key = intersect(KEYS, names(ref))
  if ("date" %in% key) ref[, date := as.Date(date)]
  m = merge(ref, new, by = key, suffixes = c(".ref", ".new"))
  if (!setequal(names(new), names(ref)) || nrow(m) != nrow(ref) || nrow(m) != nrow(new)) return("FAILED (other rows or columns)")
  var = if (table == "summary") sub("^.*_histsoc_default_([a-z-]+)_.*$", "\\1", m$file) else if ("variable" %in% key) m$variable else ""
  worst = character()
  for (col in setdiff(names(ref), key)) {
    a = m[[paste0(col, ".new")]]; b = m[[paste0(col, ".ref")]]
    if (!is.numeric(b)) { if (!identical(as.character(a), as.character(b))) return(paste0("FAILED (", col, ")")); next }
    d = ifelse(is.na(a) & is.na(b), 0, ifelse(is.na(a) | is.na(b), Inf, abs(a - b)))
    if (all(d <= 1e-9 * pmax(1, abs(b), na.rm = TRUE))) next
    bad = d > (1 + 1e-9) * allowed(table, col, var, b)
    days = table == "values" & var %in% SWITCH                    # single days may differ
    if (any(bad & !days) || any(tapply(bad & days, paste(m$model, var), mean) > 0.02))
      return(sprintf("FAILED (%s: %d values differ, by up to %.3g)", col, sum(bad), max(d)))
    worst = c(worst, sprintf("%s up to %.2g", col, max(d)))
  }
  if (length(worst)) paste0("within tolerance (", paste(worst, collapse = ", "), ")") else "identical"
}

res = vapply(names(current), function(n) compare(n, current[[n]], fread(file.path(ref_dir, paste0(n, ".csv")))), "")
for (n in names(res)) log_msg(sprintf("%-18s %s", n, res[[n]]))
if (any(startsWith(res, "FAILED"))) { log_msg("standard test: FAILED"); quit(status = 1) }
log_msg("standard test: PASSED, results", if (all(res == "identical")) "identical to" else "within tolerance of", "test/reference/")
