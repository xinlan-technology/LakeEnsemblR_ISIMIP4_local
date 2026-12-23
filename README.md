# LakeEnsemblR runs for the ISIMIP4a local lakes

Runs four lake models (FLake, GLM, GOTM, Simstrat) with
[LakeEnsemblR](https://github.com/aemon-j/LakeEnsemblR) for the 77 lakes of the
ISIMIP4a `lakes_local` sector, from the forcing download to the checked ISIMIP
files. Adapted from [ISIMIP3_LER](https://github.com/aemon-j/ISIMIP3_LER);
[docs/methods.md](docs/methods.md) describes the set-up and what differs.

- Models: `flake-ler-local`, `glm-ler-local`, `gotm-ler-local`, `simstrat-ler-local`
- Experiment: `gswp3-era5_obsclim_histsoc_default`, 1901-2025, after a spin-up 1881-1900
- Output: 13 daily variables, 8 of them also monthly (GOTM without `lwup`)

## Data

The input data are not part of this repository; both sources are public:

| data | source | size |
|---|---|---|
| Climate forcing: ISIMIP4a GSWP3-ERA5, daily, 0.5 degree | [ISIMIP repository](https://data.isimip.org): [obsclim 1901-2025](https://files.isimip.org/ISIMIP4a/InputData/climate/atmosphere/obsclim/global/daily/historical/GSWP3-ERA5/), [spinclim 1881-1900](https://files.isimip.org/ISIMIP4a/InputData/climate/atmosphere/spinclim/global/daily/historical/GSWP3-ERA5/) | 227 GB |
| Lake observations, depths and areas | [ISIMIP4_Local_Lakes_ObsData](https://github.com/ISIMIP-LAKE/ISIMIP4_Local_Lakes_ObsData), commit [a4c2a4e](https://github.com/ISIMIP-LAKE/ISIMIP4_Local_Lakes_ObsData/tree/a4c2a4ea5a99482d97cfaa8cd3a4adcdc06cbc30) | 0.3 GB |

Steps 02 and 03 download them and check every file. Please cite both sources and
the data providers they name.

## Steps

| `scripts/` | what the step does |
|---|---|
| 01 | list the forcing files (done: `config/forcing_manifest.csv`) |
| 02, 03 | download the forcing and the observations |
| 04 | extract the daily forcing of each lake |
| 05 | prepare depths and areas, observations, initial profiles and light extinction |
| 06, 07 | set up and run the calibration |
| 08 | tables of the best parameters and their scores |
| 09 | production runs 1881-2025 |
| 10 | write the ISIMIP files and the scores |
| 11 | check every file |

`R/` holds the functions of the steps, `hpc/` the Slurm jobs, `docker/` the container
image (R 4.4.1, LakeEnsemblR 1.2.9 and the four models), `config/` the LakeEnsemblR
template and the lists of the input files, `test/` the standard test.

## Set-up

Run all commands in bash, from the folder of this repository. On the cluster, run the
downloads (02, 03) on a login node and everything else in an interactive job, for
example `srun --cpus-per-task=1 --mem=8G --time=4:00:00 --pty bash`. If the jobs need
an account or a partition, export `SBATCH_ACCOUNT` or `SBATCH_PARTITION`.

1. Build the container image on a computer with Docker, copy it to the cluster
   and convert it there with Singularity or Apptainer:

   ```bash
   docker buildx build --platform linux/amd64 --provenance=false --sbom=false -t ler-isimip4:0.6 --load docker
   docker save ler-isimip4:0.6 -o ler-isimip4_0.6.tar
   ```
   ```bash
   singularity build ler-isimip4_0.6.sif docker-archive:ler-isimip4_0.6.tar
   ```

   If there is no room for its temporary files, export `SINGULARITY_TMPDIR` and
   `SINGULARITY_CACHEDIR` with a larger folder first.

2. Name the image and the data folder, in every new session:

   ```bash
   export SIF=/path/to/ler-isimip4_0.6.sif
   export DATA=/path/to/data
   mkdir -p logs "$DATA"
   ```

3. Copy the settings and fill in `contact` and `institution` (written into the
   ISIMIP files):

   ```bash
   test -e settings.yaml || cp settings_template.yaml settings.yaml
   ```

4. Download the data:

   ```bash
   bash scripts/02_download_forcing.sh config/forcing_manifest.csv "$DATA/forcing/global"
   bash scripts/03_get_observations.sh "$DATA" a4c2a4ea5a99482d97cfaa8cd3a4adcdc06cbc30
   ```

   Then extract the forcing of the lakes and of the standard test:

   ```bash
   bash hpc/run_in_container.sh Rscript scripts/04_extract_forcing.R
   bash hpc/run_in_container.sh Rscript scripts/04_extract_forcing.R 2011_2020 /data/test/forcing
   ```

   The global files (`$DATA/forcing/global`) are not needed after this.

## Standard test

Runs steps 05-11 for Lake Erken on a few years (about 10 minutes) and compares
the results with `test/reference/`:

```bash
sbatch hpc/standard_test.sbatch
```

The log `logs/ler-test_<job>.out` must hold `standard test: PASSED`. If it does not, its
last lines show the error or the tables that differ; find the cause before you go on.
One exception: small differences of values that a second run repeats come from the
processor (after a difference in the last digits GLM can take another path for weeks)
and are no obstacle.

## Full run on Slurm

From step 1 to the end keep the code, the settings, the image, the task lists and
`$DATA/runs` unchanged.

1. Prepare the lakes, the calibration folders and the task lists:

   ```bash
   bash hpc/run_in_container.sh Rscript scripts/05_prepare_lakes.R
   bash hpc/run_in_container.sh Rscript scripts/06_setup_calibration.R
   bash hpc/run_in_container.sh Rscript hpc/make_tasks.R
   ```

2. Calibrate ten lakes first (59 of the 461 tasks):

   ```bash
   lakes="Kilpisjarvi Ngoring Thun Kivu Tahoe Bosumtwi Argyle Taihu Villasjon GreatPond"
   bash hpc/submit_calibration.sh ${lakes:?}
   ```

   When the tasks have ended, run both lines again: tasks that were stopped (time
   limit, memory, node failure) go on where they stopped. Repeat until it prints
   `all calibration tasks complete`. Then check them:

   ```bash
   bash hpc/run_in_container.sh Rscript scripts/08_best_parameters.R ${lakes:?}
   bash hpc/run_in_container.sh Rscript hpc/calibration_summary.R ${lakes:?}
   ```

   Both must end without an error. Look at every note and failed run the summary lists.

3. Calibrate all lakes in the same way, with the three `bash` commands of step 2
   without `${lakes:?}`. Complete tasks are not run again.

4. Production runs, then the ISIMIP files. Both replace earlier results of the same lake:

   ```bash
   job=$(sbatch --parsable --array=1-$(wc -l < hpc/production_tasks.txt) hpc/production.sbatch) &&
   sbatch --dependency=afterany:${job%%;*} --array=1-$(wc -l < hpc/isimip_tasks.txt) hpc/write_isimip.sbatch
   ```

5. When both have ended, check the files and that the submission is complete:

   ```bash
   bash hpc/run_in_container.sh Rscript scripts/11_check_outputs.R --submission
   ```

   It takes a few hours; start it in a new interactive job (`--time=8:00:00`). It must
   report 0 errors. Values outside the ranges of the
   [ISIMIP4 protocol](https://protocol4.isimip.org) are warnings.
   Before an upload, also run [isimip-qc](https://github.com/ISI-MIP/isimip-qc).

The results are in `$DATA/output/`: `isimip/` (the files to submit), `scores/`
(comparison with the observations), `calibration/`, `flake_selection/` (the FLake sets
step 09 tried), `parameters_used.csv`, `checks.csv` and `summary.csv`.

### Resources

| job | tasks | asked for per task | time |
|---|---|---|---|
| calibration | 461 | 16 cores, 40 GB, 24 h | half below 20 minutes, four above 24 h; about 12,500 core hours in all |
| production | 307 | 1 core, 16 GB, 24 h | up to about 5 h |
| ISIMIP files | 77 | 1 core, 16 GB, 8 h | up to about 35 minutes |

The times are estimates. Have 300 GB free for the runs and results, and 230 GB more
for the global forcing until step 04 is done.
A calibration task needs up to 28 GB of temporary disk; if the node has less, submit
with `LER_TMP=/path/folder bash hpc/submit_calibration.sh [lake ...]`.

### If a task fails

- `sacct -j <job> --format=JobID%20,State,ExitCode,Elapsed,MaxRSS | grep -v COMPLETED`
  lists the tasks that failed; the log in `logs/` names the reason.
- When the cause is gone, submit it again: calibration with
  `bash hpc/submit_calibration.sh [lake ...]`, the others with
  `sbatch --array=<task numbers> hpc/production.sbatch` (or `hpc/write_isimip.sbatch`).
  After a production task, also submit the file task of its lake again (its line in
  `hpc/isimip_tasks.txt`).
- A calibration run that fails is repeated once and then recorded as failed. To run
  such sets again, delete the files that
  `grep -lE ',(failed|timeout|no output|read error),' $DATA/runs/calibration/<lake>/<run>/results/*.csv`
  lists and submit the calibration again.
- "no usable calibration run (sediment)": no FLake set passes the sediment check in this
  lake; leave FLake out there, as in Villasjon ([docs/methods.md](docs/methods.md)).
- More time or memory: `SBATCH_TIMELIMIT=72:00:00 bash hpc/submit_calibration.sh [lake ...]`,
  `SBATCH_MEM_PER_NODE=64G ...`.
- "locked by job ...": another job runs the same task; wait until it has ended.
- "changed since it was set up": the settings, inputs or image changed after step 06.
  Undo the change, or run the command the message names, as
  `bash hpc/run_in_container.sh Rscript scripts/06_setup_calibration.R ...`; it deletes
  the results of that folder.

## Licence

GPL-3.0 ([LICENSE](LICENSE)), as ISIMIP3_LER, from which parts of the code and the
configuration template are adapted. Each patch in `docker/patches/` has the licence of
the program it changes: GLM and gotmtools GPL-3.0, LakeEnsemblR GPL-2.0.
