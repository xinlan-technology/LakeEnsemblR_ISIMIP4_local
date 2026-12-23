# From the production runs, write the daily and monthly ISIMIP NetCDF files of each lake and
# model and the lake's score file <output>/scores/<lake>.csv.
# Usage: Rscript scripts/10_write_isimip.R [lake ...]
source("R/utils.R")
source("R/calibration.R")
source("R/model_output.R")
source("R/isimip_output.R")
source("R/production.R")
s = load_settings()
days = seq(as.Date(sprintf("%d-01-01", s$first_year)), as.Date(sprintf("%d-12-31", s$last_year)), by = "day")
pkg = c(FLake = "FLakeR", GLM = "GLM3r", GOTM = "GOTMr", Simstrat = "SimstratR")
binary = c(FLake = "FLake (FLakeR binary)", GLM = if (file.exists("/opt/glm/PROVENANCE.txt")) readLines("/opt/glm/PROVENANCE.txt", n = 1) else "GLM",
           GOTM = "GOTM (GOTMr binary)", Simstrat = "Simstrat 3.0.1 (SimstratR binary)")
time_note = c(
  FLake = sprintf("FLake runs day D (forcing of day D) in %d time steps of %g min; the state at the start of day D and the mean fluxes of these steps are stored at day D",
                  as.integer(s$flake_steps_per_day), 1440 / s$flake_steps_per_day),
  GLM = "GLM writes the state at the end of day D and the fluxes of day D at 'D 24:00'; stored at day D",
  GOTM = "GOTM means over the 24 h ending at D 00:00 are stored at day D (as LakeEnsemblR)",
  Simstrat = "Simstrat values at D 00:00 are stored at day D (as LakeEnsemblR)")

# Daily values of the ISIMIP variables of a model (one year at a time)
isimip_values = function(out, lev, volfun, m) {
  idx = day_index(out, days)
  x = lapply(split(idx, year(days)), function(i) isimip_block(out$block(i), lev, volfun))
  f = lapply(out$fluxes(), `[`, idx)
  c(list(watertemp = do.call(rbind, unname(lapply(x, `[[`, "watertemp")))),
    sapply(BLOCK_VARS[-1], function(v) unlist(lapply(x, `[[`, v), use.names = FALSE), simplify = FALSE), f[intersect(FLUX_VARS, model_vars(m))])
}

write_lake = function(lake) {
  row = setup_row(s, lake); models = submitted_models(s, lake)
  unlink(unlist(lapply(models, function(m) isimip_files(s, m, row$lake_site))))      # earlier files
  runs = sapply(models, function(m) production_run(s, lake, m), simplify = FALSE)
  lev = isimip_levels(row$max_depth, row$output_res)
  volfun = volume_function(fread(file.path(s$paths$prepared, lake, "hypsograph.csv")))
  obs = fread(file.path(s$paths$prepared, lake, "obs_wtemp.csv"), colClasses = list(character = "datetime"))
  obs = obs[, .(date = as.Date(substr(datetime, 1, 10)), Depth_meter, Water_Temperature_celsius)][date %in% days]
  scores = list(); at_obs = list()
  for (m in models) {
    set = runs[[m]]$set[1]
    calibration = set$calibration %||% "uncalibrated (default values of the models)"
    out = read_model(prod_folder(s, lake, m), m)
    v = isimip_values(out, lev, volfun, m)
    atts = list(contact = s$contact, institution = s$institution, references = s$references %||% "",
                model = sprintf("%s, run with LakeEnsemblR %s (R package %s %s)", binary[[m]],
                                packageVersion("LakeEnsemblR"), pkg[[m]], packageVersion(pkg[[m]])),
                simulation_round = "ISIMIP4a", sector = "lakes_local", lake_site = row$lake_site,
                comment = sprintf("%s: %s; spin-up %d to %d (before 1901 with the ISIMIP spin-up forcing spinclim); %s; production run %s", lake, calibration,
                                  s$first_year - s$spinup_years, s$first_year - 1L, time_note[[m]], runs[[m]]$id))
    files = isimip_files(s, m, row$lake_site)
    dir.create(dirname(files[1]), recursive = TRUE, showWarnings = FALSE)
    for (var in model_vars(m)) write_isimip_nc(files[[paste(var, "daily")]], var, v[[var]], days, row$lat, row$lon,
                                               lev = if (var == "watertemp") lev, atts = atts, comment = var_note(m, var))
    for (var in intersect(MONTHLY_VARS, model_vars(m))) {
      mm = monthly_means(v[[var]], days)
      write_isimip_nc(files[[paste(var, "monthly")]], var, mm$values, mm$dates, row$lat, row$lon, atts = atts,
                      comment = paste0(var_note(m, var), "; monthly mean of the daily values, stored at the first day of the month; missing if a day of the month has no value"))
    }
    at_obs[[m]] = model_at_obs(out, obs)$model
    sed = out$sediment                                  # FLake only
    scores[[m]] = data.table(lake_folder = lake, model = m, t(fit_stats(at_obs[[m]], obs$Water_Temperature_celsius)), n_obs = nrow(obs),
                             run_id = runs[[m]]$id, calibration = calibration, sediment_max = sed$t_b1_max %||% NA_real_, surface_max = sed$ts_max %||% NA_real_,
                             par_rank = set$rank %||% NA, par_round = set$round %||% NA, par_id = set$par_id %||% NA,
                             rmse_cal = set$rmse_cal %||% NA, rmse_cal_best = set$rmse_cal_best %||% NA)
    log_msg(lake, m, ": ISIMIP files written")
  }
  # common scores: on the observations every model has a value for
  common = Reduce(`&`, lapply(at_obs, is.finite))
  st = lapply(at_obs, function(x) fit_stats(x[common], obs$Water_Temperature_celsius[common]))
  scores = rbindlist(scores)[, `:=`(rmse_common = sapply(st, `[[`, "rmse"), bias_common = sapply(st, `[[`, "bias"), n_common = sum(common),
                                    common_models = paste(models, collapse = " "))]
  f = file.path(s$paths$output, "scores", paste0(lake, ".csv"))
  dir.create(dirname(f), showWarnings = FALSE)
  write_table(scores, f)
}

failed = character()
for (lake in lakes_from_args(s))
  tryCatch(write_lake(lake), error = function(e) { log_msg(lake, ": FAILED:", conditionMessage(e)); failed <<- c(failed, lake) })
if (length(failed)) { log_msg("failed:", paste(failed, collapse = ", ")); quit(status = 1) }
