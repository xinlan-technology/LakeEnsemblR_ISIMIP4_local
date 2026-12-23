# ISIMIP lakes_local variables of a model run and their NetCDF files, as the ISIMIP3
# lakes_local files: NETCDF4_CLASSIC, float32, fill value 1e20, zlib level 5, one time
# step per chunk; profiles on layer index levlak with depth(levlak) and depth_bnds.
suppressPackageStartupMessages(library(RNetCDF))
FILL = 1e20
# Variables from isimip_block and surface fluxes from R/model_output.R
BLOCK_VARS = c("watertemp", "surftemp", "bottemp", "ice", "icethick", "strat", "thermodepth", "sensheatf", "latentheatf")
FLUX_VARS = c("swup", "lwup", "lakeheatf", "momf")
VARS = c(BLOCK_VARS, FLUX_VARS)
# Variables a model does not compute (GOTM gives only net long-wave radiation)
NO_VARS = list(GOTM = "lwup")
model_vars = function(m) setdiff(VARS, NO_VARS[[m]])
FILE_VAR = c(sensheatf = "sensheatf-total")   # protocol extension 'total'
LONG = c(watertemp = "Temperature of Lake Water", surftemp = "Temperature of Lake Surface Water",
         bottemp = "Temperature of Lake Bottom Water", ice = "Lake Ice Cover", icethick = "Ice Thickness",
         strat = "Thermal Stratification", thermodepth = "Depth of Thermocline",
         sensheatf = "Sensible Heat Flux at Lake-Atmosphere Interface",
         latentheatf = "Latent Heat Flux at Lake-Atmosphere Interface",
         swup = "Upward Short-Wave Radiation Flux at Lake-Atmosphere Interface",
         lwup = "Upward Long-Wave Radiation Flux at Lake-Atmosphere Interface",
         lakeheatf = "Downward Heat Flux at Lake-Atmosphere Interface",
         momf = "Momentum Flux at Lake-Atmosphere Interface")
UNITS = c(watertemp = "K", surftemp = "K", bottemp = "K", ice = "1", icethick = "m", strat = "1",
          thermodepth = "m", sensheatf = "W m-2", latentheatf = "W m-2",
          swup = "W m-2", lwup = "W m-2", lakeheatf = "W m-2", momf = "kg m-1 s-2")
file_var = function(var) if (var %in% names(FILE_VAR)) FILE_VAR[[var]] else var
# Notes on the variables, for the files' comment
NOTES = list(
  watertemp = "volume-weighted mean temperature of each layer (bounds: depth_bnds) of the model's water column",
  surftemp = "temperature of the model's top water layer (FLake: mixed-layer temperature Ts)",
  bottemp = "temperature of the model's bottom water layer (FLake: bottom temperature Tb)",
  ice = "1 if the ice thickness is above 0",
  icethick = "ice thickness of the model, snow not included",
  strat = "1 if rho(bottemp) - rho(surftemp) >= 0.005 kg m-3 (Chen and Millero density): stable stratification, inverse stratification under ice included",
  thermodepth = paste("depth of the maximum density gradient of the model profile (rLakeAnalyzer thermo.depth, seasonal = FALSE)",
                      "on days with strat = 1, 0 on days with strat = 0; missing if the profile has fewer than 3 values"),
  sensheatf = "positive upwards (lake to atmosphere), at the surface of the water, ice or snow",
  latentheatf = "positive upwards (lake to atmosphere), at the surface of the water, ice or snow",
  swup = "short-wave radiation reflected by the surface of the water, ice or snow (the model's albedo), positive upwards",
  lwup = "long-wave radiation emitted and reflected by the surface of the water, ice or snow, positive upwards",
  lakeheatf = paste("net heat flux into the lake at the surface of the water, ice or snow, positive downwards (into the lake):",
                    "swdown - swup + lwdown - lwup - sensheatf - latentheatf with the radiation the model used"),
  momf = "magnitude of the wind stress on the surface (N m-2 = kg m-1 s-2)")
# Additions for single models; 'heat': for sensheatf, latentheatf, lwup and lakeheatf
MODEL_NOTES = list(
  FLake = list(lwup = "FLake computes the atmospheric long-wave radiation itself (air temperature, vapour pressure, cloud cover) and reflects 1% of it",
               lakeheatf = "with FLake's own atmospheric long-wave radiation (see lwup)", momf = "FLake's momentum flux, also over ice"),
  GLM = list(lwup = "with GLM's long-wave forcing of day D, the mean of the records of D-1 and D (daily forcing)",
             lakeheatf = "GLM's daily short-wave, long-wave, sensible and latent heat fluxes",
             momf = "1.2 cd U^2, as in GLM's mixing; missing on days with ice at the end of the day or the day before (no wind stress on ice in GLM)"),
  GOTM = list(heat = paste("under ice with the air below freezing GOTM's ice model (MyLake) grows the ice by Stefan's law and does not apply",
                           "its surface heat fluxes, which are then those at the ice surface temperature"),
              swup = paste("mean albedo x mean short-wave radiation of the time steps of the day (exact unless the ice cover forms or melts",
                           "during the day)"),
              lakeheatf = "GOTM's long-wave formula (Clark) gives only the net long-wave radiation (no lwup file)",
              momf = "missing on days with ice (no wind stress on ice in GOTM)"),
  Simstrat = list(heat = paste("missing on ice days with the air below freezing: Simstrat then computes no surface heat fluxes (ice growth follows",
                               "from the air temperature) and writes 0"),
                  lwup = "the emission only, Simstrat gives no reflected part",
                  lakeheatf = "under ice (air above freezing) Simstrat applies its long-wave, sensible and latent heat fluxes only when their sum is positive",
                  momf = "missing when its last time step had ice (Simstrat sets the wind under ice to 0)"))
var_note = function(m, var) paste(c(NOTES[[var]], if (var %in% c("sensheatf", "latentheatf", "lwup", "lakeheatf")) MODEL_NOTES[[m]]$heat,
                                    MODEL_NOTES[[m]][[var]]), collapse = "; ")

# Variables also written monthly: mean of the daily values of each calendar month at
# the month's first day; no value for a month with a missing day
MONTHLY_VARS = c("surftemp", "bottemp", "icethick", "latentheatf", FLUX_VARS)
# ISIMIP files of a model and lake, named "<variable> <daily or monthly>"
isimip_files = function(s, m, lake_site) {
  x = rbind(data.table(var = model_vars(m), freq = "daily"), data.table(var = intersect(MONTHLY_VARS, model_vars(m)), freq = "monthly"))
  setNames(file.path(s$paths$output, "isimip", s$model_names[[m]], sprintf("%s_gswp3-era5_obsclim_histsoc_default_%s_%s_%s_%d_%d.nc", s$model_names[[m]],
                     vapply(x$var, file_var, ""), lake_site, x$freq, s$first_year, s$last_year)), paste(x$var, x$freq))
}
monthly_means = function(x, dates) {
  v = vapply(split(x, format(dates, "%Y-%m")), mean, 0)
  list(dates = as.Date(paste0(names(v), "-01")), values = unname(v))
}

# Output levels as ISIMIP3_LER: 0, res, 2 res, ... and the maximum depth; layer bounds
# half-way between levels, from 0 to the maximum depth
isimip_levels = function(max_depth, res) {
  z = seq(0, max_depth + 1e-9, by = res)
  if (max_depth - z[length(z)] > 1e-6) z = c(z, max_depth)
  mid = (z[-1] + z[-length(z)]) / 2
  list(depth = z, bounds = cbind(c(0, mid), c(mid, max_depth)))
}

# Stratified: bottom water denser than surface water by at least STRAT_DRHO (kg m-3),
# including inverse stratification under ice
STRAT_DRHO = 0.005

# ISIMIP variables BLOCK_VARS of one block of days (R/model_output.R): watertemp as
# volume-weighted layer means, heat fluxes positive upwards; NA where GLM has no water
isimip_block = function(b, lev, volfun) {
  strat = as.numeric(density_chen(b$tb) - density_chen(b$ts) >= STRAT_DRHO)
  list(watertemp = layer_means(b, lev$bounds, volfun) + 273.15,
       surftemp = b$ts + 273.15, bottemp = b$tb + 273.15,
       ice = as.numeric(b$ice > 0), icethick = b$ice,
       strat = strat, thermodepth = thermocline_depth(b, strat),
       sensheatf = -b$qh, latentheatf = -b$qe)
}

# Write one ISIMIP NetCDF file. x: vector (dates) or matrix (dates x layers); lev: output
# layers (profiles only). Written uncompressed, then compressed and chunked by nccopy.
write_isimip_nc = function(file, var, x, dates, lat, lon, lev = NULL, atts, comment) {
  nt = length(dates); prof = is.matrix(x); fv = file_var(var)
  tmp = paste0(file, ".tmp")
  nc = create.nc(tmp, format = "classic4", clobber = TRUE)
  on.exit(try(close.nc(nc), silent = TRUE))
  dim.def.nc(nc, "time", unlim = TRUE)
  if (prof) { dim.def.nc(nc, "levlak", length(lev$depth)); dim.def.nc(nc, "bnds", 2) }
  dim.def.nc(nc, "lat", 1); dim.def.nc(nc, "lon", 1)
  att = function(v, name, value) att.put.nc(nc, v, name, if (is.character(value)) "NC_CHAR" else "NC_DOUBLE", value)

  var.def.nc(nc, "time", "NC_DOUBLE", "time")
  att("time", "standard_name", "time"); att("time", "long_name", "Time")
  att("time", "units", "days since 1901-01-01 00:00:00"); att("time", "calendar", "proleptic_gregorian")
  att("time", "axis", "T")
  if (prof) {
    var.def.nc(nc, "levlak", "NC_DOUBLE", "levlak")
    att("levlak", "standard_name", "water_layer"); att("levlak", "long_name", "Vertical Water Layer Index")
    att("levlak", "units", "-"); att("levlak", "axis", "Z"); att("levlak", "positive", "down")
    var.def.nc(nc, "depth", "NC_DOUBLE", "levlak")
    att("depth", "standard_name", "depth_below_surface")
    att("depth", "long_name", "Depth of Vertical Layer Center Below Surface")
    att("depth", "units", "m"); att("depth", "axis", "Z"); att("depth", "positive", "down")
    att("depth", "bounds", "depth_bnds")
    att("depth", "comment", paste("output levels of ISIMIP3_LER (surface, evenly spaced levels, lake bottom); each value",
                                  "is the mean over depth_bnds, half-way to the neighbouring levels"))
    var.def.nc(nc, "depth_bnds", "NC_DOUBLE", c("bnds", "levlak"))
  }
  var.def.nc(nc, "lat", "NC_DOUBLE", "lat")
  att("lat", "standard_name", "latitude"); att("lat", "long_name", "Latitude")
  att("lat", "units", "degrees_north"); att("lat", "axis", "Y")
  var.def.nc(nc, "lon", "NC_DOUBLE", "lon")
  att("lon", "standard_name", "longitude"); att("lon", "long_name", "Longitude")
  att("lon", "units", "degrees_east"); att("lon", "axis", "X")

  dims = if (prof) c("lon", "lat", "levlak", "time") else c("lon", "lat", "time")
  var.def.nc(nc, fv, "NC_FLOAT", dims)
  att.put.nc(nc, fv, "_FillValue", "NC_FLOAT", FILL)
  att.put.nc(nc, fv, "missing_value", "NC_FLOAT", FILL)
  att(fv, "long_name", LONG[[var]]); att(fv, "units", UNITS[[var]])
  att(fv, "comment", comment)
  for (a in names(atts)) att("NC_GLOBAL", a, atts[[a]])

  var.put.nc(nc, "time", as.numeric(dates - as.Date("1901-01-01")))
  if (prof) {
    var.put.nc(nc, "levlak", seq_along(lev$depth))
    var.put.nc(nc, "depth", lev$depth)
    var.put.nc(nc, "depth_bnds", t(lev$bounds))
  }
  var.put.nc(nc, "lat", lat); var.put.nc(nc, "lon", lon)
  v = if (prof) t(x) else x
  if (any(is.nan(v) | is.infinite(v))) stop(var, ": values not finite")
  v[is.na(v)] = FILL
  var.put.nc(nc, fv, array(v, dim = if (prof) c(1, 1, length(lev$depth), nt) else c(1, 1, nt)))
  close.nc(nc)
  chunks = if (prof) sprintf("time/1,levlak/%d,lat/1,lon/1", length(lev$depth)) else "time/1,lat/1,lon/1"
  st = system2("nccopy", c("-k", "nc7", "-d", "5", "-c", chunks, shQuote(tmp), shQuote(file)))
  unlink(tmp)
  if (st != 0) stop("nccopy failed for ", file)
}
