# Task lists of the Slurm arrays: hpc/calibration_tasks.txt ("<lake> <run>"),
# hpc/production_tasks.txt ("<lake> <model>") and hpc/isimip_tasks.txt ("<lake>")
# Usage: Rscript hpc/make_tasks.R
source("R/utils.R")
s = load_settings()
tk = hpc_tasks(s)
write_text(tk$calibration, "hpc/calibration_tasks.txt")
write_text(tk$production, "hpc/production_tasks.txt")
write_text(tk$isimip, "hpc/isimip_tasks.txt")
cat(length(tk$isimip), "lakes,", length(tk$calibration), "calibration and", length(tk$production), "production tasks\n")
