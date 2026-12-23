# Shared functions: settings, lakes, tasks, files, fingerprints and prepared inputs
suppressPackageStartupMessages({
  library(data.table)
  library(yaml)
})
Sys.setenv(TZ = "UTC")   # all dates in UTC

log_msg = function(...) cat(format(Sys.time(), "%F %T"), "|", ..., "\n")

# ---- settings and lakes ------------------------------------------------------------
# Settings from settings.yaml (or LER_SETTINGS), data root overridable by LER_DATA_ROOT
load_settings = function(file = Sys.getenv("LER_SETTINGS", "settings.yaml")) {
  if (!file.exists(file)) stop("Settings file not found: ", file, " (copy settings_template.yaml)")
  s = read_yaml(file)
  tpl = read_yaml("settings_template.yaml")
  miss = c(setdiff(names(tpl), names(s)), setdiff(names(tpl$calibration), names(s$calibration)))
  if (length(miss)) stop(file, " lacks ", paste(miss, collapse = ", "), " (see settings_template.yaml)")
  if (anyDuplicated(s$models) || !all(s$models %in% tpl$models)) stop(file, ": models unknown or listed twice")
  if (!isTRUE(s$spinup_years >= 1)) stop(file, ": spinup_years must be at least 1")
  root = Sys.getenv("LER_DATA_ROOT", s$data_root)
  folder = function(key, default) file.path(root, s[[key]] %||% default)
  s$paths = list(root     = root,
                 obs      = file.path(root, "upstream", "ISIMIP4_Local_Lakes_ObsData"),
                 global   = file.path(root, "forcing", "global"),
                 forcing  = folder("forcing_dir", file.path("forcing", "lakes")),
                 prepared = folder("prepared_dir", "prepared"),
                 runs     = folder("runs_dir", "runs"),
                 output   = folder("output_dir", "output"))
  s
}

# Stop unless the observation repository is the pinned commit (03_get_observations.sh)
check_obs_repo = function(s) {
  st = system2("bash", c("scripts/03_get_observations.sh", "--check", shQuote(s$paths$root), shQuote(s$obs_commit)))
  if (st != 0) stop("the observation repository is not commit ", s$obs_commit, " (scripts/03_get_observations.sh)")
}

# Lakes selected in the settings, with metadata from the observation repository
lake_table = function(s, all = FALSE) {
  lk = fread(file.path(s$paths$obs, "metadata", "lakes.csv"), encoding = "UTF-8")
  lk = lk[as.character(included) %in% c("True", "TRUE", "true")]
  if (!all && !identical(s$lakes, "all")) {
    miss = setdiff(s$lakes, lk$lake_folder)
    if (length(miss)) stop("Unknown lakes: ", paste(miss, collapse = ", "))
    lk = lk[lake_folder %in% s$lakes]
  }
  lk[]
}

# Lakes to process: the ones named on the command line, else all lakes of the settings
lakes_from_args = function(s, args = commandArgs(trailingOnly = TRUE)) {
  lakes = lake_table(s)$lake_folder
  if (!all(args %in% lakes)) stop("not a lake of the settings: ", paste(setdiff(args, lakes), collapse = ", "))
  if (length(args)) unique(args) else lakes
}

# Row of a lake in lakes_setup.csv (05_prepare_lakes.R)
setup_row = function(s, lake) {
  tab = fread(file.path(s$paths$prepared, "lakes_setup.csv"), colClasses = list(character = "lake_site"))
  row = tab[lake_folder == lake]
  if (nrow(row) != 1) stop(lake, " is not in lakes_setup.csv (run 05_prepare_lakes.R)")
  row
}

# Lake-model pairs not submitted (docs/methods.md); every step skips them
NOT_SUBMITTED = data.table(lake_folder = "Villasjon", model = "FLake")
submitted = function(lk, m) !nrow(NOT_SUBMITTED[lake_folder == lk & model == m])
submitted_models = function(s, lake) Filter(function(m) submitted(lake, m), s$models)

# Calibration runs of a model: <model>, and <model>_r2 if calibration: extra_rounds
# lists it (second round with some parameters fixed)
cal_runs = function(s, model) c(model, if (length(s$calibration$extra_rounds[[model]])) paste0(model, "_r2"))
run_model_of = function(run) sub("_r2$", "", run)
# Fixed parameters of a run (parameter, value), or NULL
fixed_parameters = function(s, run) {
  f = s$calibration$extra_rounds[[run_model_of(run)]]
  if (grepl("_r2$", run)) data.table(parameter = names(f), value = as.numeric(unlist(f)))
}
# Seed of the parameter sets of a run
run_seed = function(s, run) s$calibration$seed + grepl("_r2$", run)

# Time step of a model in the settings (FLake: steps per forcing day, Simstrat: s);
# NA for GLM and GOTM
settings_time_step = function(s, m) switch(m, FLake = as.numeric(s$flake_steps_per_day),
                                           Simstrat = as.numeric(s$simstrat_timestep), NA_real_)

# Run folders
cal_folder = function(s, lake, run) file.path(s$paths$runs, "calibration", lake, run)
prod_folder = function(s, lake, m) file.path(s$paths$runs, "production", lake, m)

# Task lists of the Slurm arrays: calibration ("<lake> <run>"), production ("<lake>
# <model>") and ISIMIP files ("<lake>")
hpc_tasks = function(s) {
  lakes = lake_table(s)$lake_folder
  tasks = function(of) unlist(lapply(lakes, function(l) paste(l, unlist(lapply(submitted_models(s, l), of)), recycle0 = TRUE)))
  list(calibration = tasks(function(m) cal_runs(s, m)), production = tasks(identity), isimip = lakes)
}

# ---- forcing, grid and physics -------------------------------------------------------
# Per-lake forcing file (obsclim or spinclim) written by 04_extract_forcing.R
forcing_file = function(s, lake_site, climate = "obsclim") {
  f = list.files(s$paths$forcing, full.names = TRUE,
                 pattern = paste0("^gswp3-era5_", climate, "_", lake_site, "_daily_[0-9]{4}_[0-9]{4}[.]csv$"))
  if (length(f) != 1) stop("Expected one ", climate, " forcing file for ", lake_site, " in ", s$paths$forcing)
  f
}
# Variables of the per-lake forcing files (ISIMIP names and units)
FORCING_VARS = c("tas", "sfcwind", "hurs", "pr", "ps", "rsds", "rlds")

# Depth resolution (m) of the ISIMIP output levels by lake depth, as ISIMIP3_LER
output_resolution = function(max_depth) {
  fcase(max_depth <= 2, 0.25, max_depth <= 20, 0.5, max_depth <= 50, 1,
        max_depth <= 100, 2, max_depth <= 300, 5, default = 10)
}
# Grid spacing (m) of GOTM and Simstrat: output resolution, at most 1 m
grid_resolution = function(max_depth) pmin(output_resolution(max_depth), 1)
# Light extinction (m-1) from maximum depth, Hakanson (1995)
kw_hakanson = function(max_depth) round(1.1925 * max_depth^(-0.424), 3)
# Density of fresh water at surface pressure (kg m-3), Chen & Millero (1986)
density_chen = function(t) {
  1000 * (0.9998395 + 6.7914e-05 * t - 9.0894e-06 * t^2 + 1.0171e-07 * t^3 -
            1.2846e-09 * t^4 + 1.1592e-11 * t^5 - 5.0125e-14 * t^6)
}

# FLake sediment check (docs/methods.md): limit of a year's mean heat flux into the
# sediment (W m-2, empirical)
SEDIMENT_QBOT_LIMIT = -5
# Maximum number of sets 09 tries when FLake runs fail the sediment check
FLAKE_MAX_CANDIDATES = 20L
# GOTM's water albedo (FLake's value)
GOTM_WATER_ALBEDO = 0.07

# ---- files ----------------------------------------------------------------------------
# Remove folder path inside folder parent
remove_inside = function(path, parent) {
  if (!dir.exists(path)) return(invisible())
  p = normalizePath(path)
  if (!startsWith(p, paste0(normalizePath(parent), "/"))) stop("Refusing to remove ", p, ": it is not inside ", parent)
  if (unlink(p, recursive = TRUE) != 0 || dir.exists(p)) stop("cannot remove ", p)
}
copy_file = function(from, to) if (!all(file.copy(from, to, recursive = dir.exists(to)))) stop("cannot copy ", from[1], " to ", to)
# Write a table, or lines of text, to <f>.tmp and rename it to f
rename_tmp = function(f) if (!file.rename(paste0(f, ".tmp"), f)) stop("cannot write ", f)
write_table = function(x, f) { fwrite(x, paste0(f, ".tmp")); rename_tmp(f) }
write_text = function(x, f) { writeLines(x, paste0(f, ".tmp")); rename_tmp(f) }
# Value of 'key' in Fortran namelist lines, without quotes, comma or comment
nml_value = function(nml, key) {
  x = grep(paste0("^ *", key, " *="), nml, value = TRUE)[1]
  trimws(gsub("['\"]", "", sub(",? *(!.*)?$", "", sub("^[^=]*= *", "", x))))
}
# md5 of files (named by file name) and of a table
md5_files = function(f) {
  md = tools::md5sum(f)
  if (anyNA(md)) stop("cannot read ", f[is.na(md)][1])
  as.list(setNames(unname(md), basename(f)))
}
md5_table = function(x) { f = tempfile("md5"); on.exit(unlink(f)); fwrite(x, f); md5_files(f)[[1]] }
# Stop if the disk of folder d does not take 20 MB
check_disk = function(d) {
  f = tempfile("disk", d); on.exit(unlink(f))
  try(writeBin(runif(2.5e6), f), silent = TRUE)
  if (!isTRUE(file.size(f) == 2e7)) stop("no space left on the disk of ", d)
}

# ---- fingerprints (fingerprint.json: what the results of a run folder depend on) ---------
# Version of each model's set-up, output reader and scoring
SETUP_VERSION = c(FLake = 1L, GLM = 1L, GOTM = 1L, Simstrat = 1L)
# Set-up a model's parameters are calibrated with
model_setup = function(m) paste0("setup ", SETUP_VERSION[[m]], if (m == "GOTM") sprintf("; water albedo %g", GOTM_WATER_ALBEDO))
# Checksums of the image files that model m depends on: R packages and patches,
# system packages, the model's binary and, for GLM, its build record and patches
IMAGE_BINARY = c(FLake = "/FLakeR/exec/nixflake", GLM = "/GLM3r/exec/nixglm", GOTM = "/GOTMr/exec/nixgotm",
                 Simstrat = "/SimstratR/exec/simstrat_linux_301")
image_md5 = function(m) {
  if (!file.exists("/opt/model_binaries.sha256")) return("not in the container")
  binary = grep(paste0(IMAGE_BINARY[[m]], "$"), readLines("/opt/model_binaries.sha256"), value = TRUE)
  patches = list.files("/opt/patches", full.names = TRUE)
  glm = startsWith(basename(patches), "GLM3_")
  c(list(binary = sub(" .*$", "", binary)),
    md5_files(c("/opt/r_packages.csv", "/opt/system_packages.txt", patches[!glm], if (m == "GLM") c("/opt/glm/PROVENANCE.txt", patches[glm]))))
}
# Parts of a fingerprint common to calibration and production runs: set-up, the lake's
# row of lakes_setup.csv, md5 of the template, prepared files, forcing and image
base_fingerprint = function(s, lake, m, prepared, start) {
  check_prepared(s, lake)
  row = setup_row(s, lake)
  forcing = c(forcing_file(s, row$lake_site, "obsclim"), if (start < as.Date("1901-01-01")) forcing_file(s, row$lake_site, "spinclim"))
  list(setup = model_setup(m), time_step = settings_time_step(s, m), sediment_limit = if (m == "FLake") SEDIMENT_QBOT_LIMIT,
       lake = lapply(as.list(row), as.character),
       inputs = md5_files(c("config/LakeEnsemblR_template.yaml", file.path(s$paths$prepared, lake, prepared), forcing)), image = image_md5(m))
}
fp_json = function(x) as.character(jsonlite::toJSON(x, auto_unbox = TRUE, digits = NA, null = "null"))
# Names of the entries in which fingerprint x differs from the one in file f
fp_changes = function(x, f) {
  flat = function(j) unlist(jsonlite::fromJSON(j, simplifyVector = FALSE))
  a = flat(fp_json(x)); b = flat(paste(readLines(f), collapse = "\n"))
  k = union(names(a), names(b))
  k[!(a[k] == b[k]) %in% TRUE]
}

# ---- prepared inputs (05) --------------------------------------------------------------
PREPARED_FILES = c("hypsograph.csv", "obs_wtemp.csv", "init_temp_prof_cal.csv", "init_temp_prof_prod.csv")
# What a lake's prepared inputs depend on and their md5 (manifest.json)
prepared_manifest = function(s, lake) list(
  settings = list(first_year = s$first_year, last_year = s$last_year, spinup_years = s$spinup_years,
                  obs_start = s$calibration$obs_start, obs_end = s$calibration$obs_end,
                  cal_spinup_years = s$calibration$spinup_years_lake[[lake]] %||% s$calibration$spinup_years, obs_commit = s$obs_commit),
  row = lapply(as.list(setup_row(s, lake)), as.character),
  files = md5_files(file.path(s$paths$prepared, lake, PREPARED_FILES)))
# Stop unless a lake's prepared inputs are those of the settings
check_prepared = function(s, lake) {
  f = file.path(s$paths$prepared, lake, "manifest.json")
  d = if (file.exists(f)) fp_changes(prepared_manifest(s, lake), f) else "no manifest.json"
  if (length(d)) stop("the prepared inputs of ", lake, " are not those of the settings (", paste(d, collapse = ", "), "): run 05_prepare_lakes.R again")
}
