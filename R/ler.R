# Set up LakeEnsemblR run folders, write parameter sets and run the models
suppressPackageStartupMessages({
  library(LakeEnsemblR)
  library(configr)
  library(glmtools)
})

# Write a LakeEnsemblR yaml with configr, keeping true/false and NULL as LER expects
write_ler_config = function(lst, file) {
  write.config(lst, file.path = file, write.type = "yaml", indent = 3L,
               handlers = list(logical = function(x) { r = ifelse(x, "true", "false"); class(r) = "verbatim"; r },
                               NULL = function(x) { r = "NULL"; class(r) = "verbatim"; r }))
}

# Create the LakeEnsemblR folder dir of a lake (row: its row of lakes_setup.csv) and model m.
#   start, stop: dates on which the run starts and ends (00:00)
#   init_file, obs_file: prepared files (obs_file "": none)
#   params: table (parameter, value), or NULL for the model's default values
setup_ler = function(dir, s, row, meteo, start, stop, init_file, obs_file, m, params = NULL) {
  dir.create(s$paths$runs, recursive = TRUE, showWarnings = FALSE)
  remove_inside(dir, s$paths$runs)
  dir.create(dir, recursive = TRUE)
  cfg = file.path(dir, "LakeEnsemblR.yaml")
  copy_file("config/LakeEnsemblR_template.yaml", cfg)
  write_table(meteo, file.path(dir, "meteo.csv"))
  prep = file.path(s$paths$prepared, row$lake_folder)
  copy_file(file.path(prep, "hypsograph.csv"), file.path(dir, "hypsograph.csv"))
  copy_file(file.path(prep, init_file), file.path(dir, "init_temp_prof.csv"))
  if (nzchar(obs_file)) copy_file(file.path(prep, obs_file), file.path(dir, "obs_wtemp.csv"))

  set = function(value, ...) input_yaml_multiple(file = cfg, value = value, verbose = FALSE, ...)
  set(row$lake_folder, key1 = "location", key2 = "name")
  set(row$lat, key1 = "location", key2 = "latitude")
  set(row$lon, key1 = "location", key2 = "longitude")
  set(row$elevation, key1 = "location", key2 = "elevation")
  set(row$max_depth, key1 = "location", key2 = "depth")
  set(row$max_depth, key1 = "location", key2 = "init_depth")
  set(paste(start, "00:00:00"), key1 = "time", key2 = "start")
  set(paste(stop, "00:00:00"), key1 = "time", key2 = "stop")
  set(if (nzchar(obs_file)) "obs_wtemp.csv" else "", key1 = "observations", key2 = "temperature", key3 = "file")
  set(row$n_levels, key1 = "model_parameters", key2 = "GOTM", key3 = "nlev")
  set(row$n_levels, key1 = "model_parameters", key2 = "Simstrat", key3 = "Grid")
  set(row$grid_res, key1 = "output", key2 = "depths")
  for (k in c("FLake", "GLM", "GOTM", "Simstrat")) set(row$kw, key1 = "input", key2 = "light", key3 = "Kw", key4 = k)
  km = s$calibration$kw_multipliers
  set(row$kw, key1 = "calibration", key2 = "Kw", key3 = "initial")
  set(signif(row$kw * km[1], 6), key1 = "calibration", key2 = "Kw", key3 = "lower")
  set(signif(row$kw * km[2], 6), key1 = "calibration", key2 = "Kw", key3 = "upper")

  if (!is.null(params)) {
    lst = read.config(cfg)
    for (i in seq_len(nrow(params))) {
      p = params$parameter[i]; v = params$value[i]
      if (p %in% c("wind_speed", "swr", "lwr")) lst[["scaling_factors"]][[m]][[p]] = v
      else if (p == "Kw") lst[["input"]][["light"]][["Kw"]][[m]] = v
      else lst[["model_parameters"]][[m]][[p]] = v
    }
    write_ler_config(lst, cfg)
  }

  export_config("LakeEnsemblR.yaml", model = m, folder = dir)
  post_setup(dir, m, s, row)
  check_disk(dir)
}

# Apply the model settings LakeEnsemblR does not make, after export_config (docs/methods.md)
post_setup = function(dir, m, s, row) {
  d = file.path(dir, m)
  switch(m, FLake = flake_post_setup(d, as.integer(s$flake_steps_per_day)), GLM = glm_post_setup(d, row$max_depth),
         GOTM = gotm_post_setup(d), Simstrat = simstrat_post_setup(d, s$simstrat_timestep, row$max_depth, row$grid_res))
}

# FLake: k time steps per forcing day, each daily record repeated k times
flake_post_setup = function(dir, k) {
  if (1440 %% k) stop("flake_steps_per_day must divide the 1440 minutes of a day")
  f = file.path(dir, "flake.nml")
  mf = file.path(dir, nml_value(readLines(f), "meteofile"))
  x = readLines(mf)
  if (length(x) * k > 1e6) stop("FLake runs at most 1,000,000 time steps, not ", length(x), " days x ", k)
  m = (0:(k - 1)) * (1440 %/% k)                         # minutes after 00:00
  write_text(paste0(rep(sub("00:00:00$", "", x), each = k), sprintf("%02d:%02d:00", m %/% 60, m %% 60)), mf)
  set = function(key, value) suppressMessages(gotmtools::input_nml(f, "SIMULATION_PARAMS", key, value))
  set("del_time_lk", 86400L %/% k)
  set("time_step_number", length(x) * k)
}

# GLM: no water loss by evaporation, fewer layers in the output file, snowfall as snow depth
glm_post_setup = function(dir, max_depth) {
  f = file.path(dir, "glm3.nml")
  nml = read_nml(f)
  nml[["debugging"]][["disable_evap"]] = TRUE
  g = nml[["glm_setup"]]
  nml[["glm_setup"]][["max_layers"]] = as.integer(min(g$max_layers, max(500, ceiling(3 * max_depth / g$max_layer_thick))))
  write_nml(nml, f)
  mf = file.path(dir, nml[["meteorology"]][["meteo_fl"]])
  met = read.table(mf, sep = ",", header = TRUE, check.names = FALSE)
  met$Snow = signif(met$Snow * 10, 8)              # GLM reads Snow as depth: 10 x water equivalent
  write.csv(met, mf, quote = FALSE, row.names = FALSE)
}

# GOTM: constant water albedo
gotm_post_setup = function(dir) {
  set = function(value, key) input_yaml_multiple(file.path(dir, "gotm.yaml"), value, key1 = "surface", key2 = "albedo", key3 = key, verbose = FALSE)
  set(0, "method")
  set(GOTM_WATER_ALBEDO, "constant_value")
}

# Simstrat: time step dt (s) with daily output, output depths down to the bottom, and a
# salinity column in the initial profile (Simstrat 3 reads 7 columns)
simstrat_post_setup = function(dir, dt, max_depth, res) {
  if (86400 %% dt) stop("simstrat_timestep must divide the 86400 s of a day")
  set = function(label, key, value) suppressMessages(input_json(file.path(dir, "simstrat.par"), label, key, value))
  set("Simulation", "Timestep s", dt)
  set("Output", "Times", 86400 / dt)
  z = seq(0, max_depth + 1e-9, by = res)
  if (max_depth - max(z) > 1e-6) z = c(z, max_depth)
  set("Output", "Depths", sprintf("[%s]", paste(signif(-z, 6), collapse = ", ")))
  f = file.path(dir, "init_cond.dat")
  x = read.table(f, header = TRUE, sep = "\t", check.names = FALSE)
  write.table(cbind(x[1:4], "S [permil]" = 0, x[5:6]), f, sep = "\t", quote = FALSE, row.names = FALSE)
}

# ---- running a model -----------------------------------------------------------
# Binary, arguments and library path of a model, as its R package calls it
model_binary = function(model) {
  f = function(p, x) system.file(x, package = p, mustWork = TRUE)
  switch(model,
         FLake    = list(exe = f("FLakeR", "exec/nixflake"), args = "flake.nml", lib = f("FLakeR", "extbin/nix")),
         GLM      = list(exe = f("GLM3r", "exec/nixglm"), args = c("--nml", "glm3.nml"), lib = f("GLM3r", "extbin/nixGLM")),
         GOTM     = list(exe = f("GOTMr", "exec/nixgotm"), args = character(), lib = f("GOTMr", "extbin/nix")),
         Simstrat = list(exe = f("SimstratR", "exec/simstrat_linux_301"), args = "simstrat.par", lib = ""))
}
# Exit statuses of a run the system stopped: not started, or ended by a signal (128 + signal)
# other than trap, abort, arithmetic error and segmentation fault
SYSTEM_EXIT = c(126, 127, setdiff(129:192, c(133, 134, 136, 139)))
# Messages about disks, memory and file systems
SYSTEM_ERROR = paste("No space left on device", "quota exceeded", "I(nput)?/O(utput)? error", "Read-only file system", "Permission denied",
                     "Stale.*file handle", "Too many open files", "Resource temporarily unavailable", "cannot allocate", "out of memory",
                     "HDF error", "error while loading shared libraries", sep = "|")
# Text as one line of printable ASCII without double quotes
plain_text = function(x) trimws(gsub("[^ -~]+|\"", " ", x, useBytes = TRUE))
# Output files that are read
model_outputs = list(FLake = "output.dat", GLM = c("output.nc", "lake.csv"), GOTM = "output.nc",
                     Simstrat = paste0(c("T", "TotalIceH", "HK", "HV", "WaterH", "HA", "HW", "Rad0", "SnowH", "WhiteIceH", "num"), "_out.dat"))
# Shell command that runs Simstrat and drops its progress bar
SIMSTRAT_QUIET = paste('"$0" "$@" 2>&1 | tr', "'\\r' '\\n' |", "grep -aEv '^ *Simulation progress [|][-#]*[|] *[0-9]+% *$';",
                       'exit "${PIPESTATUS[0]}"')

# Run one model of a run folder (timeout in s, 0 = none); console output to <model>/run.log.
# Returns status, exit code, seconds and message; an error if the system stopped the run
run_model = function(dir, model, timeout = 0) {
  owd = setwd(file.path(dir, model)); on.exit(setwd(owd))
  unlink("output", recursive = TRUE)
  if (!dir.create("output")) stop("cannot empty the output folder in ", dir)
  b = model_binary(model)
  if (model == "Simstrat") b = list(exe = "bash", args = c("-c", shQuote(SIMSTRAT_QUIET), shQuote(b$exe), b$args), lib = "")
  t0 = Sys.time()
  st = suppressWarnings(system2(b$exe, b$args, stdout = "run.log", stderr = "run.log", timeout = timeout,
                                env = if (nzchar(b$lib)) paste0("LD_LIBRARY_PATH=", shQuote(b$lib)) else character()))
  secs = round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1)
  log = plain_text(readLines("run.log", warn = FALSE, skipNul = TRUE))
  sys = grep(SYSTEM_ERROR, log, ignore.case = TRUE, value = TRUE)
  if (st %in% SYSTEM_EXIT || length(sys)) stop(model, " was stopped by the system (exit status ", st, ") ", sys[seq_len(min(1, length(sys)))])
  miss = setdiff(model_outputs[[model]], list.files("output"))
  status = if (timeout > 0 && st == 124) "timeout" else if (st != 0) "failed" else if (length(miss)) "no output" else "ok"
  lines = unique(c(head(grep("error|killed", log, ignore.case = TRUE, value = TRUE), 2), tail(log, 3)))
  list(status = status, exit = st, seconds = secs,
       message = if (status == "ok") "" else paste(c(sprintf("exit %d", st), if (length(miss)) paste("missing", paste(miss, collapse = " ")), lines), collapse = " | "))
}

# ---- calibration ---------------------------------------------------------------
# Calibrated parameters of a model from a run folder's LakeEnsemblR.yaml, in the order
# of cali_ensemble: meteorological scaling factors, Kw, model parameters
calibration_parameters = function(dir, model) {
  cal = read.config(file.path(dir, "LakeEnsemblR.yaml"))[["calibration"]]
  one = function(x, name, type) data.table(name = name, lower = as.numeric(x$lower), upper = as.numeric(x$upper),
                                          log = isTRUE(as.logical(x$log)), type = type)
  rbindlist(c(lapply(names(cal$met), function(n) one(cal$met[[n]], n, "met")),
              list(one(cal$Kw, "Kw", "kw")),
              lapply(names(cal[[model]]), function(n) one(cal[[model]][[n]], n, "model"))))
}

# Latin hypercube of n parameter sets as LakeEnsemblR cali_ensemble draws it
# (log10 for log parameters, 5 significant digits, ids p0001, p0002, ...)
lhc_parameters = function(pars, n, seed) {
  pr = cbind(pars$lower, pars$upper)
  pr[pars$log, ] = log10(pr[pars$log, ])
  set.seed(seed)
  x = FME::Latinhyper(parRange = pr, num = n)
  x[, pars$log] = 10^x[, pars$log]
  x = as.data.table(signif(x, 5))
  setnames(x, pars$name)
  x[, par_id := paste0("p", formatC(seq_len(n), width = round(log10(n)) + 1, format = "d", flag = "0"))]
  x[]
}

# Forcing file of a model in a run folder, read as LakeEnsemblR cali_ensemble reads it
read_model_met = function(dir, model) {
  cf = file.path(dir, gotmtools::get_yaml_value(file.path(dir, "LakeEnsemblR.yaml"), "config_files", model))
  f = file.path(dir, model, LakeEnsemblR:::get_model_met_name(model, cf))
  switch(model,
         GLM = read.table(f, sep = ",", header = TRUE),
         FLake = setNames(read.table(f, sep = "\t", header = FALSE),
                          c("!Shortwave_Radiation_Downwelling_wattPerMeterSquared", "Air_Temperature_celsius",
                            "Vapour_Pressure_milliBar", "Ten_Meter_Elevation_Wind_Speed_meterPerSecond",
                            "Cloud_Cover_decimalFraction", "datetime")),
         GOTM = { m = read.table(f, sep = "\t", header = TRUE); colnames(m)[1] = "!datetime"; m },
         Simstrat = read.table(f, sep = "\t", header = TRUE))
}

# Write one parameter set into a run folder with LakeEnsemblR change_pars, as
# cali_ensemble does: scaled forcing, light extinction and model parameters
apply_parameters = function(dir, model, p, pars, met) {
  dir = normalizePath(dir)
  owd = setwd(dir); on.exit(setwd(owd))
  LakeEnsemblR:::change_pars(config_file = file.path(dir, "LakeEnsemblR.yaml"), model = model,
                             pars = as.data.frame(p)[, pars$name, drop = FALSE], type = pars$type,
                             met = met, folder = dir)
}
