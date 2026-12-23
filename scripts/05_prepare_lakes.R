# Prepare the model-independent inputs of each lake (hypsograph, observations, initial
# profiles, light extinction, grid): <prepared>/<lake>/ and <prepared>/lakes_setup.csv.
# Usage: Rscript scripts/05_prepare_lakes.R [lake ...]   (default: lakes in settings)
source("R/utils.R")
source("R/lake_inputs.R")
s = load_settings()
check_obs_repo(s)
cal = s$calibration
lk = lake_table(s)
minus_years = function(d, n) seq(d, by = paste(-n, "years"), length.out = 2)[2]
prod_start = as.Date(sprintf("%d-01-01", s$first_year - s$spinup_years))
first_day = as.Date(sprintf("%d-01-01", s$first_year)); last_day = as.Date(sprintf("%d-12-31", s$last_year))
max_obs_depths = 500        # more distinct observation depths than this: bin them

# Write the inputs of one lake; returns its row of lakes_setup.csv
prepare_lake = function(lake) {
  row = lk[lake_folder == lake]
  h = read_hypsometry(s, lake, row$lake_site)
  max_depth = max(h$hyps$Depth_meter)
  res = output_resolution(max_depth); grid = grid_resolution(max_depth)
  # observation window
  from = max(first_day, if (nzchar(cal$obs_start %||% "")) as.Date(cal$obs_start) else first_day)
  to = min(last_day, if (nzchar(cal$obs_end %||% "")) as.Date(cal$obs_end) else last_day)
  o = read_obs_temp(s, lake, row$lake_site)
  # observations below the lake's maximum depth are dropped
  below = o$Depth_meter > max_depth + 1e-9
  n_below = sum(below & o$date >= from & o$date <= to)
  o = o[!below]
  # many distinct depths (CTD casts): averaged in bins of the grid resolution
  obs_bin = if (uniqueN(o$Depth_meter) > max_obs_depths) grid else NA_real_
  if (!is.na(obs_bin)) o = bin_obs_depths(o, obs_bin, max_depth)
  kw = light_extinction(row, max_depth)
  oc = o[date >= from & date <= to]
  if (!nrow(oc)) stop("no observations between ", from, " and ", to)
  n_spin = cal$spinup_years_lake[[lake]] %||% cal$spinup_years
  cal_start = min(oc$date); cal_stop = max(oc$date) + 1          # runs stop at the end of the last day
  sim_start = minus_years(cal_start, n_spin)
  if (sim_start < prod_start) stop("calibration spin-up starts before the forcing (", sim_start, ")")

  d = file.path(s$paths$prepared, lake)
  remove_inside(d, s$paths$prepared)
  dir.create(d, recursive = TRUE)
  write_table(h$hyps, file.path(d, "hypsograph.csv"))
  write_table(obs_ler(oc), file.path(d, "obs_wtemp.csv"))
  write_table(init_profile(o, sim_start, max_depth), file.path(d, "init_temp_prof_cal.csv"))
  write_table(init_profile(o, prod_start, max_depth), file.path(d, "init_temp_prof_prod.csv"))

  data.table(lake_folder = lake, lake_site = row$lake_site, lat = row$lat, lon = row$lon,
             elevation = row$elevation_m, max_depth = max_depth, hypso_flipped = h$flipped,
             hypso_surface_added = h$surface_added, obs_depth_bin = obs_bin,
             output_res = res, grid_res = grid, n_levels = ceiling(round(max_depth / grid, 6)),
             kw = kw$kw, kw_source = kw$source, cal_spinup_years = n_spin,
             sim_start_cal = sim_start, cal_start = cal_start, cal_stop = cal_stop,
             n_obs = nrow(oc), days_obs = uniqueN(oc$date), depths_obs = uniqueN(oc$Depth_meter),
             obs_below_bottom = n_below, prod_start = prod_start)
}

lakes = lakes_from_args(s)
rows = list(); failed = character()
for (lake in lakes)
  tryCatch({ rows[[lake]] = prepare_lake(lake); log_msg(lake, "prepared") },
           error = function(e) { log_msg(lake, "FAILED:", conditionMessage(e)); failed <<- c(failed, lake) })
tab = rbindlist(rows)
out = file.path(s$paths$prepared, "lakes_setup.csv")
if (file.exists(out)) tab = rbind(fread(out, colClasses = list(character = "lake_site"))[!lake_folder %in% lakes], tab, fill = TRUE)   # rows of other lakes
if (nrow(tab)) write_table(tab[order(lake_folder)], out)
for (lake in names(rows)) write_text(fp_json(prepared_manifest(s, lake)), file.path(s$paths$prepared, lake, "manifest.json"))
log_msg(length(rows), "of", length(lakes), "lakes prepared ->", out)
if (length(failed)) { log_msg("failed:", paste(failed, collapse = ", ")); quit(status = 1) }
