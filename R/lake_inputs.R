# Read observation repository files and convert inputs to LakeEnsemblR format.

# Hypsograph of a lake: depth (m) and area (m2); flipped if upside down, a 0 m level added
# if it starts below the surface
read_hypsometry = function(s, lake, site) {
  f = file.path(s$paths$obs, "LocalLakes", lake, paste0(site, "_hypsometry.csv"))
  h = fread(f)[, .(Depth_meter = DEPTH, Area_meterSquared = BATHYMETRY_AREA)]
  setorder(h, Depth_meter)
  flipped = h$Area_meterSquared[1] < h$Area_meterSquared[nrow(h)]
  if (flipped) h = h[, .(Depth_meter = max(Depth_meter) - Depth_meter, Area_meterSquared)][order(Depth_meter)]
  if (any(diff(h$Area_meterSquared) > 0)) warning(lake, ": hypsograph area grows with depth somewhere")
  surface_added = h$Depth_meter[1] > 0
  if (surface_added) h = rbind(data.table(Depth_meter = 0, Area_meterSquared = h$Area_meterSquared[1]), h)
  list(hyps = h, flipped = flipped, surface_added = surface_added)
}

# Daily water temperature observations without values flagged in the QC column
read_obs_temp = function(s, lake, site) {
  f = file.path(s$paths$obs, "LocalLakes", lake, paste0(site, "_watertemp_daily.csv"))
  o = fread(f, colClasses = list(character = c("TIMESTAMP", "QC")))
  o = o[is.na(QC) | QC == ""]
  o = o[, .(date = as.Date(TIMESTAMP, "%Y%m%d"), Depth_meter = DEPTH,
            Water_Temperature_celsius = WATERTEMP)]
  o = o[complete.cases(o)]
  setorder(o, date, Depth_meter)
  o[]
}

# Observations averaged in depth bins of 'width' m (centres at multiples of width, at
# most max_depth)
bin_obs_depths = function(o, width, max_depth) {
  o = copy(o)[, Depth_meter := pmin(floor(Depth_meter / width + 0.5) * width, max_depth)]
  o = o[, .(Water_Temperature_celsius = round(mean(Water_Temperature_celsius), 3)), by = .(date, Depth_meter)]
  setorder(o, date, Depth_meter)
  o[]
}

# Observations in LakeEnsemblR format
obs_ler = function(o) {
  o[, .(datetime = paste(format(date, "%Y-%m-%d"), "00:00:00"), Depth_meter, Water_Temperature_celsius)]
}

# Initial temperature profile: mean observed profile of the days within 1, 3 or 5 months of
# the start's day of the year (as ISIMIP3_LER), else of all days; at most 20 depths, none
# within 5 cm of the bottom; a single observed depth gives an isothermal profile
init_profile = function(o, start, max_depth) {
  doy = function(d) as.integer(format(d, "%j")) - (format(d, "%m-%d") > "02-28" & leap(d))
  dd = abs(doy(o$date) - doy(as.Date(start)))
  dd = pmin(dd, 365 - dd)
  bottom = max_depth - 0.05
  for (m in c(30, 91, 152, 183)) {
    p = o[dd <= m & Depth_meter <= bottom]
    if (nrow(p)) break
  }
  if (!nrow(p)) stop("No observations to build an initial profile")
  z = sort(unique(p$Depth_meter))
  if (length(z) > 20) {                           # snap to 20 evenly spaced depths
    grid = seq(min(z), max(z), length.out = 20)
    p[, Depth_meter := round(grid[vapply(Depth_meter, function(x) which.min(abs(grid - x)), 1L)], 2)]
  }
  p = p[, .(Water_Temperature_celsius = round(mean(Water_Temperature_celsius), 2)), by = Depth_meter]
  setorder(p, Depth_meter)
  if (nrow(p) == 1) p = data.table(Depth_meter = round(c(0, max_depth / 2, bottom), 2),
                                   Water_Temperature_celsius = p$Water_Temperature_celsius)
  p[]
}
leap = function(d) { y = as.integer(format(d, "%Y")); (y %% 4 == 0 & y %% 100 != 0) | y %% 400 == 0 }

# Secchi depths of the lake table that are in feet (docs/methods.md)
SECCHI_FEET = c(TwoSisters = 17.75, Okauchee = 6.94)

# Light extinction (m-1) and its source, as in ISIMIP3_LER: the measured value,
# else 1.7 / Secchi depth, else Hakanson (1995) from the maximum depth
light_extinction = function(row, max_depth) {
  kw = row[["light_extinction_m-1"]]; secchi = row[["secchi_m"]]; lake = row[["lake_folder"]]
  if (!is.na(kw) && kw > 0) return(list(kw = kw, source = "observed"))
  if (lake %in% names(SECCHI_FEET)) {
    if (!isTRUE(all.equal(secchi, SECCHI_FEET[[lake]])))
      stop(lake, ": Secchi depth in the lake table is ", secchi, ", not ", SECCHI_FEET[[lake]], " (feet; R/lake_inputs.R SECCHI_FEET)")
    return(list(kw = round(1.7 / (secchi * 0.3048), 3), source = "secchi_feet"))
  }
  if (!is.na(secchi) && secchi > 0) return(list(kw = round(1.7 / secchi, 3), source = "secchi"))
  list(kw = kw_hakanson(max_depth), source = "hakanson")
}

# Forcing (ISIMIP units) to LakeEnsemblR meteo format, rounded as in ISIMIP3_LER
meteo_ler = function(x) {
  data.table(datetime = paste(format(x$date, "%Y-%m-%d"), "00:00:00"),
             Air_Temperature_celsius = round(x$tas - 273.15, 4),
             Ten_Meter_Elevation_Wind_Speed_meterPerSecond = round(x$sfcwind, 4),
             Relative_Humidity_percent = round(x$hurs, 4),
             Precipitation_millimeterPerDay = round(x$pr * 86400, 4),
             Surface_Level_Barometric_Pressure_pascal = round(x$ps, 4),
             Shortwave_Radiation_Downwelling_wattPerMeterSquared = round(x$rsds, 4),
             Longwave_Radiation_Downwelling_wattPerMeterSquared = round(x$rlds, 4))
}

# Forcing of a lake and climate scenario (04_extract_forcing.R)
read_forcing = function(s, lake_site, climate) {
  x = fread(forcing_file(s, lake_site, climate), select = c("time", FORCING_VARS))
  x[, date := as.Date(time)][, time := NULL][]
}

# Forcing of a lake from 'from' to 'to': spinclim, then obsclim; a missing last day is a
# copy of the day before
lake_forcing = function(s, lake_site, from, to) {
  x = read_forcing(s, lake_site, "obsclim")
  if (from < min(x$date)) x = rbind(read_forcing(s, lake_site, "spinclim")[date < min(x$date)], x)
  x = x[date >= from & date <= to]
  if (to - 1 == max(x$date)) x = rbind(x, copy(x[.N])[, date := to])
  days = seq(from, to, by = "day")
  if (nrow(x) != length(days) || any(x$date != days) || !all(is.finite(unlist(x[, ..FORCING_VARS]))))
    stop("no complete forcing from ", from, " to ", to)
  x[]
}
