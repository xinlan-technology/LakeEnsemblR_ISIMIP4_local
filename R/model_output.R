# Read the native output of FLake, GLM, GOTM and Simstrat in a run folder and derive the
# values for the scores (07, 10) and the ISIMIP files (10). Formulas: docs/methods.md
suppressPackageStartupMessages({
  library(RNetCDF)
  library(rLakeAnalyzer)
})

NC_FILL = c(NC_FLOAT = 9.9692099683868690e36, NC_DOUBLE = 9.9692099683868690e36, NC_INT = -2147483647)   # netCDF default fill values
# Records i (increasing) of a NetCDF variable as a levels x length(i) matrix, read 2000 at a
# time; fill values become NA
nc_days = function(nc, v, i) {
  q = var.inq.nc(nc, v); nd = q$ndims
  own = "_FillValue" %in% vapply(seq_len(q$natts) - 1L, function(k) att.inq.nc(nc, v, k)$name, "")
  parts = lapply(split(i, (i - 1L) %/% 2000L), function(ii) {
    st = min(ii); ct = max(ii) - st + 1L
    a = var.get.nc(nc, v, start = c(rep(1L, nd - 1L), st), count = c(rep(NA, nd - 1L), ct), collapse = FALSE, na.mode = 1)
    if (!own && q$type %in% names(NC_FILL)) a[which(a == NC_FILL[[q$type]])] = NA
    matrix(a, ncol = ct)[, ii - st + 1L, drop = FALSE]
  })
  do.call(cbind, unname(parts))
}
# Dates of the daily records of a NetCDF file (time in hours or seconds since the start)
nc_dates = function(nc, per_day) {
  start = sub("^[a-z]+ since ", "", att.get.nc(nc, "time", "units"))
  consecutive(as.Date(substr(start, 1, 10)) + round(var.get.nc(nc, "time") / per_day))
}
# Stop unless the days are consecutive
consecutive = function(days) if (anyNA(days) || any(diff(as.numeric(days)) != 1)) stop("output days not consecutive") else days
# Stop if a value is missing or not finite
finite = function(x, what) if (all(is.finite(unlist(x)))) x else stop(what, ": values missing or not finite")
# Columns of a text file, read by name
read_columns = function(f, cols, ...) {
  x = fread(f, select = cols, ...)
  if (!identical(names(x), cols)) stop(basename(f), " lacks columns")
  x
}
# Text to numbers, with the E that Fortran drops in three-digit exponents (0.278383-213)
fortran_num = function(x) if (is.numeric(x)) x else suppressWarnings(as.numeric(sub("([0-9.])([+-][0-9]{3})$", "\\1E\\2", trimws(x))))

# ---- readers -----------------------------------------------------------------
# Each returns list(model, days, block, fluxes). block(i) gives days[i] (i increasing):
#   day, nl (layers), e (interface depths, m), t (degC) at depths node, wd (water depth),
#   v (GLM: volume above each interface, m3), ts, tb (surface, bottom), ice (m), qh, qe
#   (W m-2, into the lake), below (value below the water: "na" or "bottom");
#   FLake: h, C, D (mixed layer, shape factor, depth) in place of nl, e, t, node, wd
# fluxes() gives the surface fluxes of all days; FLake also has sediment (flake_sediment_check)

# Stop for values a block cannot have
check_block = function(b, model) {
  L = ncol(b$t); lay = matrix(seq_len(L), nrow(b$t), L, byrow = TRUE) <= b$nl & b$wd > 0     # layers of the water column
  thick = b$e[, -1, drop = FALSE] - b$e[, -(L + 1), drop = FALSE]
  if (!all(is.finite(b$t[lay])) || !isTRUE(all(thick[lay] >= 0)) || !isTRUE(all(b$ice >= 0)) ||
      (model != "Simstrat" && !all(is.finite(c(b$qh, b$qe)))))
    stop(model, " output: temperatures, layers, ice or heat fluxes missing or not possible from ", b$day[1], " to ", max(b$day))
  b
}
# Read every block of an output
check_run = function(out) {
  n = seq_along(out$days)
  for (i in split(n, (n - 1L) %/% 2000L)) out$block(i)
  out
}

# GLM: day D holds the state at the end of D and the fluxes of D
read_glm = function(dir) {
  g = file.path(dir, "GLM"); f = file.path(g, "output", "output.nc")
  nc = open.nc(f); on.exit(close.nc(nc))
  days = nc_dates(nc, 24) - 1                          # written at the end of day D
  if (max(var.get.nc(nc, "NS")) >= as.numeric(nml_value(readLines(file.path(g, "glm3.nml")), "max_layers"))) stop("GLM used all its layers (max_layers)")
  lake = read_columns(file.path(g, "output", "lake.csv"), c("time", "Daily Qh", "Daily Qe"))
  lake = lake[match(days, as.Date(substr(time, 1, 10)))]
  block = function(i) {
    nc = open.nc(f); on.exit(close.nc(nc))
    ns = nc_days(nc, "NS", i)[1, ]
    z = nc_days(nc, "z", i); tp = nc_days(nc, "temp", i); vl = nc_days(nc, "V", i)    # z: layer top heights above the bottom
    ice = nc_days(nc, "hice", i)[1, ] + nc_days(nc, "hwice", i)[1, ]
    n = length(i); L = max(ns)
    e = matrix(NA_real_, n, L + 1); t = matrix(NA_real_, n, L); v = e; node = t
    for (j in seq_len(n)) {
      m = ns[j]
      top = pmax(rev(z[1:m, j]), 0)
      if (top[1] <= 0) {                               # frozen to the bottom: no temperatures
        if (m > 1 || ice[j] <= 0) stop("GLM lake without water on ", days[i[j]])
        e[j, 1:2] = 0; v[j, 1:2] = 0; node[j, 1] = 0; next
      }
      e[j, 1:(m + 1)] = top[1] - c(top, 0)
      t[j, 1:m] = rev(tp[1:m, j])
      v[j, 1:(m + 1)] = c(0, cumsum(rev(vl[1:m, j])))
      node[j, 1:m] = (e[j, 1:m] + e[j, 2:(m + 1)]) / 2
    }
    check_block(list(day = days[i], nl = ns, e = e, t = t, node = node, wd = e[cbind(seq_len(n), ns + 1)], v = v,
                     ts = t[, 1], tb = t[cbind(seq_len(n), ns)], ice = ice, qh = lake$`Daily Qh`[i], qe = lake$`Daily Qe`[i],
                     below = "na"), "GLM")
  }
  list(model = "GLM", days = days, block = block, fluxes = function() glm_fluxes(dir, days))
}

# GOTM: day D holds means over the day that ends at D 00:00
read_gotm = function(dir) {
  f = file.path(dir, "GOTM", "output", "output.nc")
  nc = open.nc(f); on.exit(close.nc(nc))
  days = nc_dates(nc, 86400)
  block = function(i) {
    nc = open.nc(f); on.exit(close.nc(nc))
    tp = nc_days(nc, "temp", i); zi = nc_days(nc, "zi", i)   # bottom to top
    L = nrow(tp)
    e = zi[L + 1, ] - t(zi[(L + 1):1, , drop = FALSE])  # depth below each day's surface, surface first
    tt = t(tp[L:1, , drop = FALSE])
    check_block(list(day = days[i], nl = rep(L, length(i)), e = e, t = tt, node = (e[, 1:L, drop = FALSE] + e[, 2:(L + 1), drop = FALSE]) / 2,
                     wd = e[, L + 1], v = NULL, ts = tt[, 1], tb = tt[, L], ice = nc_days(nc, "Hice", i)[1, ],
                     qh = nc_days(nc, "qh", i)[1, ], qe = nc_days(nc, "qe", i)[1, ], below = "bottom"), "GOTM")
  }
  list(model = "GOTM", days = days, block = block, fluxes = function() gotm_fluxes(dir, days))
}

# Simstrat: day D holds the values at D 00:00
read_simstrat = function(dir) {
  d = file.path(dir, "Simstrat")
  start = as.Date(sprintf("%.0f-01-01", par_value(readLines(file.path(d, "simstrat.par")), "Start year")))
  tp = fread(file.path(d, "output", "T_out.dat"), header = TRUE)
  tm = tp[[1]]                                          # days since the start of the first year
  days = consecutive(start + round(tm))
  z = -as.numeric(names(tp)[-1]); o = order(z); z = z[o]          # output depths
  temp = as.matrix(tp[, lapply(.SD, fortran_num), .SDcols = -1])[, o, drop = FALSE]
  ice = simstrat_series(d, "TotalIceH"); qh = simstrat_series(d, "HK"); qe = simstrat_series(d, "HV")
  # HK = HV = 0 under ice: Simstrat computed no surface heat fluxes (strat_forcing.f90)
  nf = ice > 0 & qh == 0 & qe == 0
  qh[nf] = NA; qe[nf] = NA
  if (diff(range(simstrat_series(d, "WaterH"))) > 1e-3) stop("Simstrat water level not constant")
  P = length(z); wd = max(z[P], -min(fread(file.path(d, "hypsograph.dat"), header = TRUE)[[1]]))
  e = c(0, (z[-1] + z[-P]) / 2, wd)
  block = function(i) {
    n = length(i); t = temp[i, , drop = FALSE]
    check_block(list(day = days[i], nl = rep(P, n), e = matrix(e, n, P + 1, byrow = TRUE), t = t,
                     node = matrix(z, n, P, byrow = TRUE), wd = rep(wd, n), v = NULL,
                     ts = t[, 1], tb = t[, P], ice = ice[i], qh = qh[i], qe = qe[i], below = "bottom"), "Simstrat")
  }
  list(model = "Simstrat", days = days, block = block, fluxes = function() simstrat_fluxes(d, tm, ice, nf))
}
# A Simstrat output with one value per time (e.g. HK)
simstrat_series = function(d, v) finite(fortran_num(fread(file.path(d, "output", paste0(v, "_out.dat")), header = TRUE)[[2]]), paste("Simstrat", v))
# Numeric value of 'key' in the lines of simstrat.par
par_value = function(par, key) {
  re = sprintf('.*"%s" *: *([-+.0-9eE]+).*', key)
  as.numeric(sub(re, "\\1", grep(re, par, value = TRUE)[1]))
}

# FLake: day D holds the state at the start of D and the mean fluxes of D
read_flake = function(dir) {
  d = file.path(dir, "FLake"); nml = readLines(file.path(d, "flake.nml"))
  D = as.numeric(nml_value(nml, "depth_w_lk"))
  k = as.integer(round(86400 / as.numeric(nml_value(nml, "del_time_lk"))))      # steps per day
  stamp = fread(file.path(d, nml_value(nml, "meteofile")), header = FALSE, sep = "\t", select = 6L, colClasses = list(character = 6L))[[1]]
  out = read_columns(file.path(d, nml_value(nml, "outputfile")), c("Ts", "Tb", "h_ML", "C_T", "H_ice", "Q_se", "Q_la", "T_B1", "Qbot"),
                     skip = 1, header = TRUE)
  if (nrow(out) != length(stamp)) stop("FLake output has ", nrow(out), " steps for ", length(stamp), " forcing records")
  out = finite(out[, lapply(.SD, fortran_num)], "FLake output")
  first = seq(1L, length(stamp), by = k)                      # first step of each day
  days = consecutive(as.Date(substr(stamp[first], 1, 10)))
  day_mean = function(x) colMeans(matrix(x, nrow = k))
  qh = day_mean(out$Q_se); qe = day_mean(out$Q_la)
  # yearly and whole-run max of T_B1 and Ts, yearly mean Qbot (flake_sediment_check)
  years = out[, .(steps = .N, t_b1_max = max(T_B1), ts_max = max(Ts), qbot_mean = mean(Qbot)), by = .(year = rep(year(days), each = k))]
  years[, complete := steps == k * as.integer(as.Date(paste0(year + 1L, "-01-01")) - as.Date(paste0(year, "-01-01")))]
  sediment = list(years = years, t_b1_max = max(out$T_B1), ts_max = max(out$Ts))
  out = out[first]
  block = function(i) {
    day = days[i]; x = out[i]
    list(day = day, ts = x$Ts, tb = x$Tb, h = x$h_ML, C = x$C_T, D = D, ice = x$H_ice, qh = qh[i], qe = qe[i], below = "na")
  }
  list(model = "FLake", days = days, block = block, sediment = sediment, fluxes = function() flake_fluxes(d, nml, k))
}

# FLake sediment check of read_flake()$sediment (docs/methods.md): fails if in a complete
# year max T_B1 > max Ts or mean Qbot < SEDIMENT_QBOT_LIMIT, or if max T_B1 > max Ts over
# the run. Returns ok, message and the failing years
flake_sediment_check = function(sed) {
  cy = sed$years[complete == TRUE]
  hot = cy[t_b1_max > ts_max]; flux = cy[qbot_mean < SEDIMENT_QBOT_LIMIT]
  msg = c(if (nrow(hot)) sprintf("upper sediment warmer than the year's warmest surface water in %d year(s) (%s; by up to %.2f K)",
                                 nrow(hot), year_ranges(hot$year), max(hot$t_b1_max - hot$ts_max)),
          if (nrow(flux)) sprintf("mean heat flux into the sediment below %g W m-2 in %d year(s) (%s; lowest %.1f W m-2)",
                                  SEDIMENT_QBOT_LIMIT, nrow(flux), year_ranges(flux$year), min(flux$qbot_mean)),
          if (sed$t_b1_max > sed$ts_max) sprintf("upper sediment up to %.2f degC, surface water at most %.2f degC over the run",
                                                 sed$t_b1_max, sed$ts_max))
  list(ok = !length(msg), message = paste(msg, collapse = "; "), years = year_ranges(sort(unique(c(hot$year, flux$year)))))
}
# "1975-1988, 1990" from sorted years
year_ranges = function(y) {
  if (!length(y)) return("")
  g = cumsum(c(1, diff(y) != 1))
  paste(tapply(y, g, function(x) if (length(x) > 1) paste0(x[1], "-", x[length(x)]) else as.character(x)), collapse = ", ")
}

# Read a model's output, which must cover the whole run
read_model = function(dir, model) {
  out = switch(model, FLake = read_flake(dir), GLM = read_glm(dir), GOTM = read_gotm(dir), Simstrat = read_simstrat(dir))
  run = as.Date(substr(unlist(yaml::read_yaml(file.path(dir, "LakeEnsemblR.yaml"))$time[c("start", "stop")]), 1, 10))
  if (min(out$days) != run[1] || max(out$days) != run[2] - (model %in% c("FLake", "GLM")))
    stop(model, " output from ", min(out$days), " to ", max(out$days), ", the run from ", run[1], " to ", run[2])
  out
}
# Indices of the requested days in an output
day_index = function(out, days) {
  i = match(days, out$days)
  if (anyNA(i)) stop(out$model, " output misses ", sum(is.na(i)), " of ", length(days), " days")
  i
}

# Score a run against the observations: fit statistics, status ("ok", "read error",
# "sediment") and message
score_run = function(dir, model, obs) tryCatch({
  out = check_run(read_model(dir, model))
  st = fit_stats(model_at_obs(out, obs)$model, obs$Water_Temperature_celsius)
  if (!is.finite(st[["rmse"]])) stop("no model value at the observations")
  chk = if (model == "FLake") flake_sediment_check(out$sediment) else list(ok = TRUE, message = "")
  list(st = st, status = if (chk$ok) "ok" else "sediment", message = chk$message)
}, error = function(e) list(st = fit_stats(NA, NA), status = "read error", message = plain_text(conditionMessage(e))))

# ---- surface fluxes ------------------------------------------------------------
# Daily ISIMIP swup, lwup (upward), lakeheatf (into the lake), W m-2, and momf (N m-2) at
# the surface, from each model's own fluxes and forcing; NA where the model computes none.
# Formulas for the settings of config/LakeEnsemblR_template.yaml: docs/methods.md
SIGMA = 5.67e-8                     # Stefan-Boltzmann constant (W m-2 K-4)

# GLM: day D from lake.csv and the forcing records of D-1 and D
glm_fluxes = function(dir, days) {
  g = file.path(dir, "GLM"); nml = readLines(file.path(g, "glm3.nml"))
  met = read_columns(file.path(g, nml_value(nml, "meteo_fl")), c("Date", "ShortWave", "LongWave", "WindSpeed"), colClasses = list(character = "Date"))
  x = read_columns(file.path(g, "output", "lake.csv"), c("time", "Daily Qsw", "Daily Qlw", "Daily Qh", "Daily Qe",
                                                         "Blue Ice Thickness", "White Ice Thickness"))
  x = x[match(days, as.Date(substr(time, 1, 10)))]
  k = match(days, as.Date(substr(met$Date, 1, 10))); n = length(k)
  kp = c(k[1], k[-n])                                              # first day: GLM uses the day itself as the day before
  qsw = x$`Daily Qsw`; qlw = x$`Daily Qlw`
  ice = x$`Blue Ice Thickness` + x$`White Ice Thickness` > 0      # at the end of the day
  before = c(ice[1], ice[-n])                                      # at the end of the day before
  u = (met$WindSpeed[kp] + met$WindSpeed[k]) / 2
  list(swup = met$ShortWave[k] - qsw, lwup = (met$LongWave[kp] + met$LongWave[k]) / 2 - qlw,
       lakeheatf = qsw + qlw + x$`Daily Qh` + x$`Daily Qe`,
       momf = ifelse(ice | before, NA_real_, 1.2 * as.numeric(nml_value(nml, "cd")) * u^2))   # no wind stress on ice
}

# GOTM: means over the day ending at D 00:00 (no lwup); the first record is the initial state
gotm_fluxes = function(dir, days) {
  g = file.path(dir, "GOTM"); y = yaml::read_yaml(file.path(g, "gotm.yaml"))
  n = 86400 / as.numeric(y$time$dt); sw = y$surface$meteo$swr
  met = fread(file.path(g, sw$file), header = FALSE, sep = "\t", skip = 1, select = c(1L, as.integer(sw$column) + 1L),
              colClasses = list(character = 1L), col.names = c("time", "sw"))
  k = match(days, as.Date(substr(met$time, 1, 10))); kp = c(NA, k[-length(k)])
  # mean shortwave at the ends of the day's n time steps (linear between records)
  sbar = met$sw[kp] + (met$sw[k] - met$sw[kp]) * (n + 1) / (2 * n)
  nc = open.nc(file.path(g, "output", "output.nc")); on.exit(close.nc(nc))
  get = function(v) { x = nc_days(nc, v, seq_along(days))[1, ]; x[1] = NA; x }
  swup = get("albedo") * sbar
  list(swup = swup, lakeheatf = sbar - swup + get("ql") + get("qh") + get("qe"),
       momf = ifelse(get("Hice") > 0, NA_real_, as.numeric(y$physical_constants$rho_0) * sqrt(get("tx")^2 + get("ty")^2)))   # no wind stress on ice
}

# Simstrat: at D 00:00, from its last time step; nf: days without heat fluxes
simstrat_fluxes = function(d, tm, ice, nf) {
  par = readLines(file.path(d, "simstrat.par"))
  met = fread(file.path(d, sub('.*"Forcing" *: *"([^"]+)".*', "\\1", grep('"Forcing" *: *"', par, value = TRUE))), select = c(1L, 2L, 3L, 5L))
  setnames(met, c("t", "u", "v", "sw"))
  met = met[match(round(tm, 6), round(t, 6))]
  x = sapply(c("HA", "HW", "HK", "HV", "Rad0", "SnowH", "WhiteIceH"), function(v) simstrat_series(d, v), simplify = FALSE)
  num = fread(file.path(d, "output", "num_out.dat"), header = TRUE)
  if (any(c(lengths(x), nrow(num)) != length(tm))) stop("Simstrat output incomplete")
  # open water in the last step: viscosity at the surface from wind stress
  open = fortran_num(num[[which(as.numeric(names(num)[-1]) == 0) + 1L]]) > 1e-6
  W = sqrt(met$u^2 + met$v^2) * par_value(par, "f_wind"); SW = met$sw
  alb = ifelse(x$SnowH > 0, 0.7, ifelse(x$WhiteIceH > 0, 0.35, 0.25))         # top layer of the ice cover
  swup = ifelse(!open & ice > 0, alb * SW, SW - x$Rad0 / (1 - par_value(par, "beta_sol")))
  poly = function(W) -7.12e-7 * W^2 + 7.387e-5 * W + 6.605e-4
  C10 = par_value(par, "c10") * switch(par_value(par, "WindDragModel"), 1, poly(W),
                                       ifelse(W <= 0.1, 0.06215, ifelse(W <= 3.85, 0.0044 * pmax(W, 0.1)^(-1.15), poly(W))))
  na = function(x, drop) { x[drop | seq_along(x) == 1] = NA_real_; x }   # the first record is the initial state
  list(swup = na(swup, FALSE), lwup = na(-x$HW, nf), lakeheatf = na(SW - swup + x$HA + x$HW + x$HK + x$HV, nf),
       momf = na(1.2 * C10 * W^2, !open))
}

# FLake: means of the steps of day D
flake_fluxes = function(d, nml, k) {
  met = fread(file.path(d, nml_value(nml, "meteofile")), header = FALSE, sep = "\t", select = c(1L, 2L, 3L, 5L))
  setnames(met, c("sw", "ta", "ea", "cl"))
  out = read_columns(file.path(d, nml_value(nml, "outputfile")), c("ufr_w", "Q_se", "Q_la", "Q_lww", "H_ice", "H_snow"), skip = 1, header = TRUE)
  out = finite(out[, lapply(.SD, fortran_num)], "FLake output")
  # albedo per step (flake_interface): water 0.07; ice and snow from the surface temperature
  tsfc = (-out$Q_lww / (0.99 * SIGMA))^0.25
  alb = ifelse(out$H_ice >= 1e-9 | out$H_snow >= 1e-5, 0.6 - 0.5 * exp(-95.6 * (273.15 - tsfc) / 273.15), 0.07)
  # atmospheric longwave radiation as FLake computes it (SfcFlx_lwradatm)
  Ta = met$ta + 273.15
  b = pmin(pmax((Ta - 253.15) / 10, 0), 5); b0 = pmin(floor(b), 4)
  low = c(0.76, 0.49, 0.35, 0.26, 0.20, 0.15)                          # low-cloud coefficients, 253.15 to 303.15 K
  cc = low[b0 + 1] + (low[b0 + 2] - low[b0 + 1]) * (b - b0)
  lw_in = SIGMA * Ta^4 * pmin(0.61 + 0.005 * sqrt(met$ea * 100), 0.732) * (1 + cc * met$cl^2)
  dm = function(x) colMeans(matrix(x, nrow = k))
  list(swup = dm(alb * met$sw), lwup = dm(-out$Q_lww + 0.01 * lw_in),
       lakeheatf = dm((1 - alb) * met$sw + 0.99 * lw_in + out$Q_lww + out$Q_se + out$Q_la), momf = dm(1000 * out$ufr_w^2))
}

# ---- FLake profile -------------------------------------------------------------
# T(z) = Ts for z <= h, else Ts - (Ts - Tb) phi(zeta), zeta = (z - h) / (D - h), phi the
# shape function of shape factor C (Mironov 2008); phi_int: integral of phi from 0 to zeta
flake_phi = function(x, C) x * (40 / 3 * C - 20 / 3 + x * (18 - 30 * C + x * (20 * C - 12 + x * (5 / 3 - 10 / 3 * C))))
flake_phi_int = function(x, C) x^2 * ((20 / 3 * C - 10 / 3) + x * ((6 - 10 * C) + x * ((5 * C - 3) + x * (1 / 3 - 2 / 3 * C))))
# Temperature at depths z on days j of a block (z and j of equal length)
flake_temp = function(z, b, j) {
  ts = b$ts[j]; tb = b$tb[j]; h = b$h[j]; C = b$C[j]; th = b$D - h
  x = ifelse(th > 1e-9, pmin(pmax((z - h) / pmax(th, 1e-9), 0), 1), 0)
  out = ifelse(z <= h, ts, ts - (ts - tb) * flake_phi(x, C))
  out[z > b$D + 1e-9] = NA
  out
}
# Integral of T from the surface to depth z, all days of a block (z scalar)
flake_heat = function(z, b) {
  z = min(z, b$D); h = pmin(b$h, b$D); th = b$D - h
  x = ifelse(th > 1e-9, pmax(z - h, 0) / pmax(th, 1e-9), 0)
  b$ts * z - (b$ts - b$tb) * th * flake_phi_int(x, b$C)
}

# ---- derived quantities ---------------------------------------------------------
# Model temperature at points (day row j of the block, depth): linear between nodes,
# constant beyond them; below the water column NA or the bottom value (b$below)
temp_at_points = function(b, j, depth) {
  if (!is.null(b$h)) return(flake_temp(depth, b, j))   # FLake
  out = rep(NA_real_, length(depth))
  for (k in unique(j)) {
    s = which(j == k); n = b$nl[k]
    x = b$node[k, 1:n]; y = b$t[k, 1:n]
    v = if (n == 1) rep(y, length(s)) else approx(x, y, depth[s], rule = 2, ties = mean)$y
    if (b$below == "na") v[depth[s] > b$wd[k] + 1e-9] = NA
    out[s] = v
  }
  out
}

# Function of depth x: volume (m3) above x from the hypsograph (area linear in depth)
volume_function = function(hyps) {
  z = as.numeric(hyps$Depth_meter); a = as.numeric(hyps$Area_meterSquared)
  cv = c(0, cumsum(diff(z) * (a[-length(a)] + a[-1]) / 2))
  function(x) {
    x = pmin(pmax(x, 0), max(z))
    j = findInterval(x, z, rightmost.closed = TRUE, all.inside = TRUE)
    dz = x - z[j]; slope = (a[j + 1] - a[j]) / (z[j + 1] - z[j])
    cv[j] + a[j] * dz + slope * dz^2 / 2
  }
}

# Volume-weighted mean temperature of layers 'bounds' (K x 2: top, bottom depth) per day of
# a block; NA below the water column, the last layer reaches its bottom. Volumes: GLM's
# own, else the hypsograph 'volfun'; FLake exact (uniform area)
layer_means = function(b, bounds, volfun) {
  K = nrow(bounds); n = length(b$day)
  out = matrix(NA_real_, n, K)
  if (!is.null(b$h)) {                                 # FLake, exact
    for (k in seq_len(K)) {
      top = bounds[k, 1]; bot = if (k == K) b$D else min(bounds[k, 2], b$D)
      if (top < b$D) out[, k] = (flake_heat(bot, b) - flake_heat(top, b)) / (bot - top)
    }
    return(out)
  }
  # mean of each layer: sum(t_l * v_l) / sum(v_l) over the model layers l it overlaps
  for (j in seq_len(n)) {
    m = b$nl[j]; e = b$e[j, 1:(m + 1)]; t = b$t[j, 1:m]; wd = e[m + 1]
    if (!(wd > 1e-9)) next                             # no water (GLM frozen to the bottom): NA
    dvl = if (is.null(b$v)) diff(volfun(e)) else diff(b$v[j, 1:(m + 1)])   # volume of each model layer
    top = pmin(bounds[, 1], wd); bot = pmin(bounds[, 2], wd); bot[K] = wd
    ok = which(bot - top > 1e-9)
    lt = findInterval(top[ok], e, rightmost.closed = TRUE, all.inside = TRUE)
    lb = findInterval(bot[ok], e, rightmost.closed = TRUE, all.inside = TRUE)
    kk = rep(seq_along(ok), lb - lt + 1L); ll = sequence(lb - lt + 1L, from = lt)
    lo = pmax(top[ok][kk], e[ll]); hi = pmin(bot[ok][kk], e[ll + 1L]); th = pmax(hi - lo, 0)
    vl = if (is.null(b$v)) pmax(volfun(hi) - volfun(lo), 0) else
      ifelse(th > 0, dvl[ll] * th / (e[ll + 1L] - e[ll]), 0)
    s = rowsum(cbind(t[ll] * vl, vl, t[ll] * th, th), kk, reorder = TRUE)
    # a layer without volume (rounding of the hypsograph): weighted by thickness
    out[j, ok] = ifelse(s[, 2] > 0, s[, 1] / s[, 2], s[, 3] / s[, 4])
  }
  out
}

# Thermocline depth per day of a block: thermo.depth (no mixed cutoff) where strat is 1,
# 0 where strat is 0, NA where strat is NA, the profile has < 3 values or no depth is found
thermocline_depth = function(b, strat) {
  n = length(b$day); out = rep(NA_real_, n)
  out[strat %in% 0] = 0
  for (j in which(strat %in% 1)) {
    if (!is.null(b$h)) {                               # FLake: 201 points down to D
      z = seq(0, b$D, length.out = 201); w = flake_temp(z, b, rep(j, length(z)))
    } else {
      m = b$nl[j]; z = b$node[j, 1:m]; w = b$t[j, 1:m]
    }
    if (length(z) < 3) next
    td = thermo.depth(w, z, seasonal = FALSE, mixed.cutoff = 0)
    if (length(td) == 1 && is.finite(td)) out[j] = td
  }
  out
}

# Model at the observations: obs (date, Depth_meter, Water_Temperature_celsius)
# gets a column 'model' (NA where the model has no value at that depth)
model_at_obs = function(out, obs) {
  d = sort(unique(obs$date))
  b = out$block(day_index(out, d))
  obs = copy(obs)
  obs[, model := temp_at_points(b, match(date, d), Depth_meter)]
  obs[]
}

# Goodness of fit over the pairs where both values exist
fit_stats = function(sim, obs) {
  ok = is.finite(sim) & is.finite(obs); n = sum(ok)
  if (!n) return(c(rmse = NA_real_, bias = NA_real_, mae = NA_real_, nse = NA_real_, r = NA_real_, n = 0))
  d = sim[ok] - obs[ok]
  c(rmse = sqrt(mean(d^2)), bias = mean(d), mae = mean(abs(d)),
    nse = 1 - sum(d^2) / sum((obs[ok] - mean(obs[ok]))^2),
    r = if (n > 2) suppressWarnings(cor(sim[ok], obs[ok])) else NA_real_, n = n)
}
