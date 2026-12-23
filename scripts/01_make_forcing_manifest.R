# List the ISIMIP4a GSWP3-ERA5 forcing files (obsclim 1901-2025; spinclim, the
# spin_years before 1901) with URL, size and sha512 in config/forcing_manifest.csv.
# Run once from the repository root.
library(jsonlite)
options(scipen = 99)

vars = c("tas", "sfcwind", "hurs", "pr", "ps", "rsds", "rlds")  # as in ISIMIP3_LER
spin_years = 20                           # spinup_years of the settings
sets = list(                              # ISIMIP dataset versions used in this study
  obsclim  = list(version = "20261013", years = 1901:2025),
  spinclim = list(version = "20261020", years = (1901 - spin_years):1900))
api = "https://data.isimip.org/api/v1/datasets/"
out = file.path("config", "forcing_manifest.csv")

file_years = function(name) {             # "..._daily_1881_1890.nc" -> 1881:1890
  y = as.integer(regmatches(name, regexec("_([0-9]{4})_([0-9]{4})\\.nc$", name))[[1]][2:3])
  y[1]:y[2]
}

rows = list()
for (cl in names(sets)) {
  for (v in vars) {
    q = fromJSON(paste0(api, "?simulation_round=ISIMIP4a&climate_forcing=gswp3-era5",
                         "&climate_scenario=", cl, "&climate_variable=", v, "&page_size=10"),
                  simplifyVector = FALSE)
    ds = Filter(function(d) grepl(paste0("/", cl, "/"), d$path), q$results)
    stopifnot(length(ds) == 1, ds[[1]]$version == sets[[cl]]$version)
    for (f in ds[[1]]$files) {
      if (!any(file_years(f$name) %in% sets[[cl]]$years)) next
      stopifnot(f$checksum_type == "sha512")
      rows[[length(rows) + 1]] = data.frame(variable = v, name = f$name, url = f$file_url,
                                             size = f$size, sha512 = f$checksum, climate = cl)
    }
  }
}
man = do.call(rbind, rows)
man = man[order(man$climate, man$variable, man$name, method = "radix"), ]
stopifnot(!anyDuplicated(man$name),
          sum(man$climate == "obsclim") == 7 * 13, sum(man$climate == "spinclim") == 7 * 2)
# each scenario and variable covers all its years
for (cl in names(sets)) for (v in vars) {
  y = unlist(lapply(man$name[man$climate == cl & man$variable == v], file_years))
  stopifnot(all(sets[[cl]]$years %in% y))
}
write.csv(man, out, row.names = FALSE, quote = FALSE)
cat(nrow(man), "files,", round(sum(man$size) / 1e9, 1), "GB ->", out, "\n")
