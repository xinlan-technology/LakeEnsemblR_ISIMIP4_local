# Check the ISIMIP files against the protocol, the settings and the production runs; writes
# <output>/checks.csv, summary.csv and, without errors, parameters_used.csv (else exit 1).
# Usage: Rscript scripts/11_check_outputs.R [--submission]
#   --submission: the settings and files must be those of the complete submission
source("R/utils.R")
source("R/calibration.R")
source("R/isimip_output.R")
source("R/production.R")
s = load_settings()
args = commandArgs(trailingOnly = TRUE)
if (!all(args == "--submission")) stop("Usage: Rscript scripts/11_check_outputs.R [--submission]")
submission = length(args) > 0
days = seq(as.Date(sprintf("%d-01-01", s$first_year)), as.Date(sprintf("%d-12-31", s$last_year)), by = "day")
month = format(days, "%Y-%m")
dates = list(daily = days, monthly = as.Date(paste0(unique(month), "-01")))
root = file.path(s$paths$output, "isimip")
# Ranges of the ISIMIP4 protocol (values outside: warnings)
RANGE = list(watertemp = c(273, 313), surftemp = c(273, 313), bottemp = c(273, 313), ice = c(0, 1), icethick = c(0, 100),
             strat = c(0, 1), thermodepth = c(0, 300), sensheatf = c(-50, 250), latentheatf = c(-50, 250),
             swup = c(0, 250), lwup = c(0, 600), lakeheatf = c(-400, 600), momf = c(0, Inf))
# Ranges of values a lake can have (values outside: errors)
LIMIT = list(watertemp = c(268.15, 323.15), surftemp = c(268.15, 323.15), bottemp = c(268.15, 323.15), ice = c(0, 1), icethick = c(0, 10),
             strat = c(0, 1), thermodepth = c(0, Inf), sensheatf = c(-1000, 1000), latentheatf = c(-1000, 1000),
             swup = c(-1, 1000), lwup = c(0, 1000), lakeheatf = c(-1000, 1000), momf = c(0, 10))

problems = list(); stats = list(); expected = character(); used = list()
add = function(level, where, ...) problems[[length(problems) + 1]] <<- data.table(file = where, level = level, problem = paste0(...))

# Check the format, attributes and range of a file; returns its values
check_file = function(f, var, freq, row, run_id) {
  b = basename(f); fv = file_var(var); prof = var == "watertemp"
  err = function(ok, ...) if (!isTRUE(ok)) add("error", b, ...)
  # header with compression and chunking
  header = system2("ncdump", c("-hs", shQuote(f)), stdout = TRUE)
  want = c(sprintf("float %s(time, %slat, lon) ;", fv, if (prof) "levlak, " else ""), paste0(fv, ":_FillValue = 1.e+20f ;"),
           sprintf('%s:long_name = "%s" ;', fv, LONG[[var]]), sprintf('%s:units = "%s" ;', fv, UNITS[[var]]),
           paste0(fv, ":_DeflateLevel = 5 ;"), paste0(fv, ":_ChunkSizes = 1, "), ':_Format = "netCDF-4 classic model" ;',
           'time:units = "days since 1901-01-01 00:00:00" ;', 'time:calendar = "proleptic_gregorian" ;')
  miss = want[!vapply(want, function(w) any(grepl(w, header, fixed = TRUE)), TRUE)]
  err(!length(miss), "header without ", paste(miss, collapse = " "))
  nc = open.nc(f); on.exit(close.nc(nc))
  err(identical(as.numeric(var.get.nc(nc, "time")), as.numeric(dates[[freq]] - as.Date("1901-01-01"))), "time axis")
  err(max(abs(c(var.get.nc(nc, "lat") - row$lat, var.get.nc(nc, "lon") - row$lon))) < 1e-6, "coordinates")
  if (prof) {
    lev = isimip_levels(row$max_depth, row$output_res)
    err(all.equal(c(var.get.nc(nc, "depth"), var.get.nc(nc, "depth_bnds")), c(lev$depth, t(lev$bounds))), "depths")
  }
  att = list(contact = s$contact, institution = s$institution, references = s$references %||% "", simulation_round = "ISIMIP4a",
             sector = "lakes_local", lake_site = row$lake_site)
  value = function(a) tryCatch(att.get.nc(nc, "NC_GLOBAL", a), error = function(e) "")       # "": not in the file
  for (a in names(att)) err(identical(value(a), att[[a]]), a, " is not that of the settings")
  err(endsWith(value("comment"), paste("production run", run_id)), "not written from the last production run (run 10_write_isimip.R again)")
  x = var.get.nc(nc, fv)                               # fill values become NA
  r = RANGE[[var]]; l = LIMIT[[var]]
  span = sprintf(" (min %.4g, max %.4g)", min(x, na.rm = TRUE), max(x, na.rm = TRUE))
  out = sum(x < r[1] | x > r[2], na.rm = TRUE)
  if (out) add("warning", b, out, " values outside the protocol range ", r[1], " to ", r[2], span)
  err(!any(x < l[1] | x > l[2], na.rm = TRUE), "values no lake can have", span)
  stats[[b]] <<- data.table(file = b, n = sum(!is.na(x)), n_missing = sum(is.na(x)), mean = signif(mean(x, na.rm = TRUE), 7),
                            min = signif(min(x, na.rm = TRUE), 7), max = signif(max(x, na.rm = TRUE), 7), n_outside_range = out)
  if (prof) x else as.vector(x)
}

# Check the files of a lake and model
check_pair = function(lake, m) {
  what = paste(m, lake); row = setup_row(s, lake)
  files = isimip_files(s, m, row$lake_site)
  expected <<- c(expected, files)
  run = production_run(s, lake, m)
  if (!all(file.exists(files))) stop(sum(!file.exists(files)), " files missing, e.g. ", basename(files[!file.exists(files)][1]))
  v = Map(function(f, k) check_file(f, sub(" .*", "", k), sub(".* ", "", k), row, run$id), files, names(files))
  names(v) = names(files)
  d = setNames(v[paste(model_vars(m), "daily")], model_vars(m))
  err = function(ok, ...) if (!all(ok)) add("error", what, ...)

  # days with ice, without wind stress (ice that day or the day before; Simstrat's can also come and
  # go within a day) and without water (GLM frozen to the bottom)
  ice = d$ice %in% 1
  calm = ice | c(TRUE, ice[-length(ice)]) | (m == "Simstrat" & d$surftemp < 274.15)
  dry = m == "GLM" & is.na(d$watertemp[1, ]) & ice
  # days on which a variable may be missing
  may_miss = function(var) switch(var, surftemp = , bottemp = , strat = dry, thermodepth = dry | d$strat %in% 1, momf = m != "FLake" & calm,
                                  sensheatf = , latentheatf = , lwup = , lakeheatf = m == "Simstrat" & ice, FALSE)
  for (var in setdiff(model_vars(m), "watertemp")) err(!is.na(d[[var]]) | may_miss(var), var, " missing on days that should have a value")
  na = is.na(d$watertemp)
  err(!na[1, ] | dry, "watertemp without a top layer value")
  err(diff(na) >= 0, "a watertemp layer without a value above one with a value")
  if (m %in% c("GOTM", "Simstrat")) err(!na, "watertemp missing within the water column")

  same = function(ok) ok | is.na(ok)
  err(ice == (d$icethick > 0), "ice is not 1 exactly where icethick is above 0")
  drho = density_chen(d$bottemp - 273.15) - density_chen(d$surftemp - 273.15)
  err(same(d$strat == (drho >= STRAT_DRHO) | abs(drho - STRAT_DRHO) < 1e-5), "strat does not follow from surftemp and bottemp")
  err((d$thermodepth %in% 0) == (d$strat %in% 0), "thermodepth is not 0 exactly where strat is 0")
  err(same(d$thermodepth <= row$max_depth + 1e-6), "thermodepth below the lake bottom")
  for (var in intersect(MONTHLY_VARS, model_vars(m))) {
    want = monthly_means(d[[var]], days)$values; got = v[[paste(var, "monthly")]]
    tol = 1e-6 * pmax(1, vapply(split(abs(d[[var]]), month), max, 0))
    err(is.na(got) == is.na(want) & same(abs(got - want) <= tol), var, ": monthly values are not the means of the daily values")
  }
  note = function(n, ...) if (n) add("warning", what, n, " days ", ...)
  note(sum(dry), "without liquid water (ice thicker than the lake)")
  note(sum(d$icethick > row$max_depth), "with ice thicker than the maximum depth of the lake")
  note(sum(is.na(d$thermodepth) & d$strat %in% 1), "with strat 1 and no thermodepth (fewer than 3 values in the profile, or none found)")

  score = fread(file.path(s$paths$output, "scores", paste0(lake, ".csv")))[model == m]
  err(identical(score$run_id, run$id), "the score file is not that of the last production run (run 10_write_isimip.R again)")
  if (!is.null(run$set)) used[[what]] <<- run$set[, ..SET_COLUMNS]
}

# Settings of the complete submission: those of the template, own contact and institution,
# calibrated parameters with the record of the calibration
check_submission = function() {
  err = function(ok, ...) if (!isTRUE(ok)) add("error", "settings", ...)
  tpl = read_yaml("settings_template.yaml")
  same = function(a, b, keys) for (k in keys) err(identical(fp_json(a[[k]]), fp_json(b[[k]])), k, " is not that of settings_template.yaml")
  same(s, tpl, setdiff(names(tpl), c("data_root", "contact", "institution", "references", "calibration", "best_parameters")))
  same(s$calibration, tpl$calibration, setdiff(names(tpl$calibration), c("batch_size", "first_run_timeout")))
  for (k in c("contact", "institution")) err(nzchar(s[[k]]) && s[[k]] != tpl[[k]], k, " is empty or that of settings_template.yaml")
  err(tryCatch(is.null(check_obs_repo(s)), error = function(e) FALSE), "the observation repository is not that of the settings")
  if (s$best_parameters == "defaults") err(FALSE, "best_parameters: defaults, the uncalibrated values of the models")
  else if (s$best_parameters != "") for (x in used) {        # a parameter file
    runs = cal_runs(s, x$model[1]); n = length(runs)
    ok = x$calibration_obs_md5 == md5_files(file.path(s$paths$prepared, x$lake_folder[1], "obs_wtemp.csv"))[[1]] &
      x$calibration_n_sets == paste(rep(s$calibration$n_samples, n), collapse = ";") &
      x$calibration_seed == paste(vapply(runs, function(r) run_seed(s, r), 0), collapse = ";") &
      lengths(strsplit(as.character(x$calibration_folder_md5), ";")) == n & lengths(strsplit(as.character(x$calibration_results_md5), ";")) == n
    err(all(ok), x$model[1], " ", x$lake_folder[1], ": the parameters are not recorded as those of the submission's calibration")
  }
}

for (lake in lake_table(s)$lake_folder) for (m in submitted_models(s, lake))
  tryCatch(check_pair(lake, m), error = function(e) add("error", paste(m, lake), conditionMessage(e)))
for (f in setdiff(list.files(root, recursive = TRUE, full.names = TRUE, all.files = TRUE), expected))
  add(if (submission) "error" else "warning", basename(f), "file not expected for these settings")
if (grepl("@example[.]|Firstname|Lastname", s$contact)) add(if (submission) "error" else "warning", "settings", "placeholder contact")
if (submission) check_submission()

res = rbind(data.table(file = character(), level = character(), problem = character()), rbindlist(problems))
write_table(res, file.path(s$paths$output, "checks.csv"))
write_table(rbindlist(stats), file.path(s$paths$output, "summary.csv"))
f = file.path(s$paths$output, "parameters_used.csv"); errors = sum(res$level == "error")
if (normalizePath(f, mustWork = FALSE) != normalizePath(s$best_parameters, mustWork = FALSE)) {        # not if it is the parameter file of these settings
  unlink(f)
  if (!errors && length(used)) write_table(rbindlist(used)[order(lake_folder, model)], f)
}
log_msg(length(expected), "files expected,", length(stats), "read;", errors, "errors,", nrow(res) - errors, "warnings ->", file.path(s$paths$output, "checks.csv"))
# number of problems of each kind
kinds = res[, .N, keyby = .(level, problem = gsub("^[0-9]+|[0-9]+(?= of )|(?<=min |max )[^ ,)]+", "#", problem, perl = TRUE))]
cat(sprintf("%-7s %5d x %s\n", kinds$level, kinds$N, kinds$problem), sep = "")
if (errors) quit(status = 1)
