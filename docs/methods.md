# Methods

The set-up follows [ISIMIP3_LER](https://github.com/aemon-j/ISIMIP3_LER) (commit
3ba8f23), the LakeEnsemblR runs of the ISIMIP3 local lakes. This page gives the
choices and what differs from it.

## Inputs

- **Forcing**: the 0.5 degree cell that holds the lake, unchanged. For 10 lakes
  the cell lies more than 300 m above the lake (Thun 730 m, Kinneret 580 m), so
  their forcing is colder than at the lake.
- **Longwave radiation**: GLM and Simstrat read it. FLake and GOTM compute it
  from a cloud cover that LakeEnsemblR derives from the shortwave radiation.
- **Water balance**: no inflows or outflows; evaporation does not lower GLM's
  water level. FLake gets no precipitation. No salinity in any lake, not even in
  Kivu, where salt keeps warmer deep water stable.
- **Depth**: the deepest point of the hypsograph (ISIMIP3_LER: the larger of that
  and the depth in the lake table). FLake runs at the mean depth.
- **Location**: from the lake table of the observations. For Bosumtwi the
  protocol's lake list gives a place about 300 km further east.
- **Observations**: values with a quality flag and values below the lake's
  deepest point are left out. In the 9 lakes observed at more than 500 distinct
  depths, the values of each day are averaged in bins of the grid spacing.
- **Light extinction (Kw)**: the lake table's value (29 lakes), else 1.7 / Secchi
  depth (47), else Hakanson (1995) from the depth (1). The table gives the Secchi
  depths of Two Sisters (17.75) and Okauchee (6.94) in feet, as the records of
  the Wisconsin Department of Natural Resources in the Water Quality Portal show;
  they are converted.
- **Levels**: every 0.25 m in lakes up to 2 m deep, 0.5 m (20 m), 1 m (50 m), 2 m
  (100 m), 5 m (300 m), 10 m (deeper). The layers of GOTM and Simstrat have the
  same spacing, but at most 1 m (ISIMIP3_LER: up to 10 m).

## Models

### FLake

- **Time step**: 18 steps of 80 minutes per day, each day's forcing repeated.
  With LakeEnsemblR's one step per day the bottom sediment scheme is unstable:
  bursts of the bottom heat flux of thousands of W m-2 and surface temperatures up
  to 276 degC. 18 is the most with which 1881-2025 stays below 1,000,000 steps;
  FLake's binary crashes soon after. FLake's bottom temperature still depends on
  the step: between 18 and 24 steps its daily values differ by more than 1 K (RMSD)
  in 16 of 76 lakes, at most 3.5 K (Argyle); the surface temperature differs by at
  most 0.2 K (RMSD).
- **Sediment check**: with some parameter sets the sediment gets warmer than the
  lake and heats it for years. A run fails if, in a complete calendar year, the
  upper sediment gets warmer than the year's warmest surface water or the mean
  heat flux from the sediment into the water is above 5 W m-2, or if over the
  whole run the upper sediment gets warmer than the warmest surface water. A
  calibration run that fails is not used. If a production run fails, the next
  best set is run, at most 20; `output/flake_selection/` records them.
- **Sediment base**: 4 degC in every lake, as in LakeEnsemblR. In warm lakes the
  sediment takes heat from the water all the time (in trial runs up to 7 W m-2 on
  average, Edward).
- **Villasjon** is not submitted for FLake. FLake's depth is 0.5 m there, 70% of the
  light reaches the bottom, and no parameter set tried passed the sediment check.
  If no set passes in another lake, leave it out in the same way when no job is waiting
  or running: `NOT_SUBMITTED` in `R/utils.R`, then `hpc/make_tasks.R` and the lake's
  file task.

### GLM

GLM 3.1.0, built from source with seven fixes, replaces the 3.1.1 binary of GLM3r,
for which no public source was found. Without the fixes both gave the same results for
all 77 lakes in 3-year runs. The header of each patch in `docker/patches/` explains it:

| patch `GLM3_...` | what it fixes |
|---|---|
| `daily_shortwave` | sign of the solar declination; no sunlight in polar day; each day's sunlight mixed with the day before's |
| `ice_turbulent_wind` | almost no sensible heat flux between ice and air |
| `snow_water_once` | water of snowfall on open water added twice |
| `open_water_freezing` | heat loss of open water at 0 degC ignored; Laramie hardly froze in 26 of 124 winters |
| `single_layer` | reading and writing outside the array in a lake with one layer |
| `no_restart_under_ice` | a new ice cover started while white ice was left, whose water was lost |
| `frazil_iceoff_heat` | ice left at ice-off melted without taking heat from the lake |

The first two are ported from [Daniel Mercado-Bettin's
fixes](https://github.com/danielmerbet/GLM) of GLM 4, the fifth is the code of
GLM 4.0.0, which still has the other four problems.

- `Snow` x 10: LakeEnsemblR writes the water of the snowfall, GLM reads its depth.
- `max_layers` is limited to keep the output files small.
- The transfer coefficients are neutral (`atm_stab = 0`), as in ISIMIP3_LER.
- Under ice GLM's surface water can cool a little below 0 degC, since the heat that
  melts the ice from below is taken from it without a limit.

### GOTM

- **Water albedo**: 0.07, as in FLake. GOTM's default (Payne) depends on the
  height of the sun at every step, but GOTM spreads the daily shortwave over all
  24 hours, and at night the albedo is 0.72: open water absorbed only 58-70% of
  the shortwave in the lakes tested.

### Simstrat

- **Time step**: 150 s (ISIMIP3_LER: 3600 s). With 3600 s the surface stays
  colder than the water below on days of strong cooling (up to 8.5 K in Tahoe).
  Halving 150 s changes the daily surface, bottom and layer temperatures of
  2011-2020 by at most 0.1 K (RMSD) in 76 of the 77 lakes (Mellersta Harrsjon:
  0.103 K, from two ice-off days).
- **Initial profile**: LakeEnsemblR writes six columns, Simstrat 3.0.1 reads seven
  and so loses every second level; a salinity column of 0 is added.
- **Output depths**: listed down to the bottom. LakeEnsemblR's end above it in
  27 lakes, by up to 0.81 m.

### LakeEnsemblR

- Simstrat's light extinction is written into the run folder, not the working
  directory (`LakeEnsemblR_simstrat_kw_folder.patch`).
- The clear-sky radiation behind the cloud cover is a mean of one-minute values;
  gotmtools' hourly values fail in polar day and are too low in summer
  (`gotmtools_calc_cc.patch`).
- The models' own output is read with `R/model_output.R`, not with LakeEnsemblR's
  readers, which stretch FLake's profile, place GOTM's cells half a cell too high
  and date GLM's values one day late.

## Calibration

- Observations of 1901-2025 after a spin-up of 1 year (Kivu, Tahoe: 5 years).
- Latin hypercube of 2000 sets per model with a fixed seed. Second round, as
  ISIMIP3_LER, of another 2000 sets: GOTM with `k_min` = 1e-8, Simstrat with
  `a_seiche` = 0.
- The set with the lowest RMSE of water temperature over all observations, of both
  rounds, is used, among the runs compared with at least 98% as many observations as
  the best covered run. A run that fails is repeated once.

| model | calibrated parameters (range) |
|---|---|
| all | wind speed x 0.25-1.5, shortwave x 0.7-1.3, Kw x 0.7-1.3 |
| FLake | `c_relax_C` 0.0001-0.01, `fetch_lk` 500-3000 m, `depth_bs_lk` 2-8 m |
| GLM | `coef_mix_hyp` 0.1-2, `coef_mix_conv` 0.1-0.3, `coef_mix_turb` 0.35-0.65 |
| GOTM | `k_min` 1.4e-7 to 1e-5, `h0b` 0.025-0.075, `const_num` 2.5e-4 to 7.5e-4 |
| Simstrat | `a_seiche` 0.0008-0.003, `hgeo` 0-0.5, `cd` 0.00075-0.00325 |

`const_num` has no effect with GOTM's turbulence method used here, nor `cd` with
`a_seiche` = 0; both are kept as in ISIMIP3_LER.

## Production runs

1881-1900 with the ISIMIP spin-up climate (spinclim), then 1901-2025 with obsclim,
from the mean observed profile around 1 January.

## Output

| variable | definition |
|---|---|
| `watertemp` | volume-weighted mean temperature of each layer (bounds: `depth_bnds`) |
| `surftemp`, `bottemp` | top and bottom layer (FLake: its surface and bottom temperature) |
| `icethick`, `ice` | ice thickness without snow; 1 if it is above 0 |
| `strat` | 1 if the bottom water is denser than the surface water by at least 0.005 kg m-3 (ISIMIP3_LER: 0.1) |
| `thermodepth` | depth of the largest density gradient if `strat` is 1 (missing if the profile has fewer than 3 values or none is found), else 0 |
| `sensheatf` (in the files `sensheatf-total`), `latentheatf` | heat fluxes, positive upwards |
| `swup`, `lwup` | shortwave radiation reflected, longwave radiation emitted and reflected |
| `lakeheatf` | net heat flux into the lake, with the radiation the model used: swdown - swup + lwdown - lwup - sensheatf - latentheatf |
| `momf` | wind stress on the surface |

`surftemp`, `bottemp`, `icethick`, `latentheatf`, `swup`, `lwup`, `lakeheatf` and
`momf` are also written as monthly means; a month with a day without a value has
none.

The surface fluxes are those of each model:

| | FLake | GLM | GOTM | Simstrat |
|---|---|---|---|---|
| `swup` | albedo x shortwave; water 0.07, ice by its temperature | shortwave less what GLM absorbs | albedo x shortwave; water 0.07, ice 0.3 | water: shortwave less what Simstrat absorbs; ice: albedo 0.25, white ice 0.35, snow 0.7 |
| `lwup` | emission + 1% of its own atmospheric longwave | longwave forcing less GLM's net longwave | none: GOTM gives only the net longwave | emission |
| `momf` | its momentum flux, also over ice | 1.2 cd U^2 | its wind stress | 1.2 C10 U^2 |

**Day of a value**

| model | stored at day D |
|---|---|
| FLake | temperatures and ice at the start of D, fluxes as the mean of D |
| GLM | state at the end of D and fluxes of D (ISIMIP3_LER: at D + 1) |
| GOTM | means over the 24 hours that end at D 00:00 |
| Simstrat | values at D 00:00 |

The forcing of a day is used differently too: FLake takes record D for all of D, GLM
the mean of D-1 and D (shortwave: D), GOTM and Simstrat interpolate between the
records, each placed at 00:00. So the models' values of a day can be up to about half
a day apart.

**Missing values**

- `watertemp` has no value in layers below a model's water column. FLake's ends at
  the lake's mean depth, so its deeper levels are missing on every day (Erken: 12 of
  22 levels).
- Simstrat computes no surface heat fluxes on ice days with the air below freezing
  (`sensheatf`, `latentheatf`, `lwup`, `lakeheatf`): in trial runs on 22% of all
  days in the median lake with ice, 62% in Toolik.
- GLM, GOTM and Simstrat put no wind stress on ice (`momf`).
- GLM has no liquid water in Villasjon (1 m deep) on about 5% of the days, when
  the ice is as thick as the lake: no temperatures, `strat` and `thermodepth`.
  GOTM and Simstrat keep water under ice thicker than this lake.

Step 11 counts the missing values of every file (`output/summary.csv`). Values
outside the protocol's ranges are model results and are written unchanged.

## Another commit of the observations

Step 03 checks the observations against `config/obs_manifest_<commit>.sha256`. To
use another commit, set `obs_commit` in the settings files, make its list with this
command in a clone at that commit, and move the file to `config/`:

```bash
git ls-files -z | grep -zvE '(__pycache__/|[.]pyc$)' | LC_ALL=C sort -z | xargs -0 sha256sum > obs_manifest_<commit>.sha256
```
