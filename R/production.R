# Parameter sets, fingerprint and record of the production runs

# Parameters the template calibrates for model m: met scaling factors, Kw, model parameters
template_parameters = function(m) {
  cal = yaml::read_yaml("config/LakeEnsemblR_template.yaml")$calibration
  c(names(cal$met), "Kw", names(cal[[m]]))
}

# Parameter sets for the production run of a lake and model, best first (columns as
# calibrated_sets), by the setting best_parameters: the calibration's (""), the one of a
# file, or NULL ("defaults")
production_sets = function(s, lake, m) {
  f = s$best_parameters
  if (f == "defaults") return(NULL)
  if (f == "") return(calibrated_sets(s, lake, m, read_calibration(s, lake, m)))
  x = fread(f)[lake_folder == lake & model == m]
  if (!identical(sort(x$parameter), sort(template_parameters(m))) || !all(is.finite(x$value)))
    stop(f, " does not hold one set of the ", m, " parameters of ", lake)
  if (!all(x$setup == model_setup(m)) || !all(x$time_step %in% settings_time_step(s, m)))
    stop(f, ": the ", m, " parameters of ", lake, " were calibrated with another set-up or time step")
  for (col in setdiff(SET_COLUMNS, names(x))) x[, (col) := if (col == "rank") 1L else if (col == "calibration") "parameters" else NA]
  x[, calibration := sprintf("%s; taken from %s (md5 %s)", calibration, basename(f), md5_files(f)[[1]])][]
}

# Fingerprint of a production run: settings, parameters, inputs and image
prod_fingerprint = function(s, lake, m, set) {
  c(list(run = "production", settings = s[c("first_year", "last_year", "spinup_years")],
         parameters = if (is.null(set)) "defaults" else setNames(as.list(set$value), set$parameter)),
    base_fingerprint(s, lake, m, c("hypsograph.csv", "init_temp_prof_prod.csv"), as.Date(sprintf("%d-01-01", s$first_year - s$spinup_years))))
}

# Id and parameter set of the finished production run of a lake and model; an error if there
# is none with the current settings, parameters, inputs and image
production_run = function(s, lake, m) {
  dir = prod_folder(s, lake, m); f = file.path(dir, "run_info.csv")
  if (!file.exists(f)) stop(m, ": no finished production run (09_run_production.R)")
  info = fread(f)
  sets = production_sets(s, lake, m)
  set = if (!is.null(sets)) sets[rank == info$rank]
  d = fp_changes(prod_fingerprint(s, lake, m, set), file.path(dir, "fingerprint.json"))
  if (length(d)) stop(m, ": changed since the production run: ", paste(head(d, 10), collapse = ", "))
  list(id = info$run_id, set = set)
}
