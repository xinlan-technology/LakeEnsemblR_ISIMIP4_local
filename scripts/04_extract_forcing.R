# Extract the daily forcing of each lake (nearest 0.5 degree cell with data) from the global
# ISIMIP4a GSWP3-ERA5 files: one CSV per lake and scenario; cells in forcing_cells.csv.
# Usage: Rscript scripts/04_extract_forcing.R [period] [out_dir] [--force]
#   period : only files whose name contains this text, e.g. 2011_2020 ("" or omitted: all)
#   out_dir: output folder ("" or omitted: forcing_dir of the settings)
#   --force: read the global files again (else the variables read before, in <out_dir>/parts)
source("R/utils.R")
library(ncdf4)
s = load_settings()
args = commandArgs(trailingOnly = TRUE)
force = "--force" %in% args
args = c(args[args != "--force"], "", "")
period = args[1]
out_dir = if (nzchar(args[2])) args[2] else s$paths$forcing
units = c(tas = "K", sfcwind = "m s-1", hurs = "%", pr = "kg m-2 s-1", ps = "Pa", rsds = "W m-2", rlds = "W m-2")
block = 120L                                    # days read at a time (~250 MB)

man = fread("config/forcing_manifest.csv")[grepl(period, name, fixed = TRUE)]
part_dir = file.path(out_dir, "parts")
dir.create(part_dir, recursive = TRUE, showWarnings = FALSE)
lk = lake_table(s, all = TRUE)

# Grid and data mask, from the first file
gf = man[order(climate, name)][1]
nc = nc_open(file.path(s$paths$global, gf$name))
glon = ncvar_get(nc, "lon"); glat = ncvar_get(nc, "lat")
mask = is.finite(ncvar_get(nc, gf$variable, start = c(1, 1, 1), count = c(-1, -1, 1)))
nc_close(nc)

# Great-circle distance (km) from one point to many
gc_km = function(lat1, lon1, lat2, lon2) {
  r = pi / 180
  a = sin((lat2 - lat1) * r / 2)^2 + cos(lat1 * r) * cos(lat2 * r) * sin((lon2 - lon1) * r / 2)^2
  2 * 6371 * asin(pmin(1, sqrt(a)))
}
# Nearest grid cell of each lake; on a tie the first in file order (northern, western)
cells = lk[, {
  ix = which.min(abs(glon - lon)); iy = which.min(abs(glat - lat)); fb = FALSE
  if (!mask[ix, iy]) {                            # nearest cell has no data: nearest valid cell
    v = which(mask, arr.ind = TRUE)
    d = gc_km(lat, lon, glat[v[, 2]], glon[v[, 1]])
    ix = v[which.min(d), 1]; iy = v[which.min(d), 2]; fb = TRUE
  }
  .(ix = ix, iy = iy, cell_lon = glon[ix], cell_lat = glat[iy],
    dist_km = round(gc_km(lat, lon, glat[iy], glon[ix]), 1), fallback = fb)
}, by = .(lake_folder, lake_site, lat, lon)]
write_table(cells[, !c("ix", "iy")], file.path(out_dir, "forcing_cells.csv"))
log_msg(nrow(cells), "lakes,", sum(cells$fallback), "use a fallback cell")

# Read one variable from the given files; returns list(dates, vals: days x lakes)
read_variable = function(v, files) {
  dates = list(); vals = list()
  for (f in files) {
    nc = nc_open(file.path(s$paths$global, f))
    tu = ncatt_get(nc, "time", "units")$value
    if (!grepl("^days since", tu) || !identical(ncatt_get(nc, v, "units")$value, units[[v]]) ||
        !all(ncvar_get(nc, "lon") == glon) || !all(ncvar_get(nc, "lat") == glat)) stop(f, ": unexpected units or grid")
    dates[[f]] = as.Date(sub("^days since ([0-9-]+).*$", "\\1", tu)) + floor(ncvar_get(nc, "time"))
    nt = nc$dim$time$len
    m = matrix(NA_real_, nt, nrow(cells))
    for (t0 in seq(1L, nt, by = block)) {
      n = min(block, nt - t0 + 1L)
      a = ncvar_get(nc, v, start = c(1, 1, t0), count = c(-1, -1, n), collapse_degen = FALSE)
      idx = cbind(rep(cells$ix, n), rep(cells$iy, n), rep(seq_len(n), each = nrow(cells)))
      m[t0:(t0 + n - 1L), ] = matrix(a[idx], n, nrow(cells), byrow = TRUE)
    }
    nc_close(nc)
    vals[[f]] = m
    log_msg(v, f, "done")
  }
  list(dates = do.call(c, unname(dates)), vals = do.call(rbind, unname(vals)))
}

for (cl in intersect(c("obsclim", "spinclim"), man$climate)) {
  res = list()
  for (v in FORCING_VARS) {
    fv = man[climate == cl & variable == v][order(name)]
    key = list(files = fv$name, sha512 = fv$sha512, cells = paste(cells$lake_folder, cells$ix, cells$iy))
    pf = file.path(part_dir, sprintf("%s_%s%s.rds", v, if (cl == "spinclim") "spinclim_" else "", if (nzchar(period)) period else "all"))
    p = if (file.exists(pf) && !force) tryCatch(readRDS(pf), error = function(e) NULL)
    if (identical(p$key, key)) log_msg(cl, v, ": read before") else {
      p = c(read_variable(v, fv$name), list(key = key))
      if (!all(is.finite(p$vals)) || any(diff(p$dates) != 1)) stop(cl, " ", v, ": values missing or days not consecutive")
      saveRDS(p, paste0(pf, ".tmp"))
      rename_tmp(pf)
    }
    res[[v]] = p
  }
  dates = res$tas$dates
  for (v in FORCING_VARS) stopifnot(identical(res[[v]]$dates, dates))
  y = format(range(dates), "%Y")
  for (k in seq_len(nrow(cells))) {
    dt = data.table(time = format(dates, "%Y-%m-%d"))
    # 9 significant digits: every single-precision value exactly
    for (v in FORCING_VARS) set(dt, j = v, value = signif(res[[v]]$vals[, k], 9))
    write_table(dt, file.path(out_dir, sprintf("gswp3-era5_%s_%s_daily_%s_%s.csv", cl, cells$lake_site[k], y[1], y[2])))
  }
  log_msg("wrote", nrow(cells), cl, "lake files to", out_dir)
}
