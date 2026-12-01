# 2000 Census Tract Build

Rebuilds the weighted tract-level UCMR contaminant dataset on **2000** census
block groups and tracts instead of 2010. Everything else in the method is
unchanged. This doc records what was decided, how to run it, and what's parked
for later pieces.

Branch: `tract2000` (worktree at `.claude/worktrees/tract2000`).

## Decisions

| Topic | Decision |
|---|---|
| Purpose | The final file links to data already keyed on 2000 tracts, so every column must be on 2000 tract IDs. |
| Approach | Full native rebuild: 2000 block groups + tracts with 2000 SF1 population (`P001001`), re-intersected with water systems and re-weighted. No 2010→2000 crosswalk of results. |
| Method | Identical to 2010: AK & HI included; same projections (5070 / 3338 / 3759); UCMR-only denominators; NTNCs excluded from weights; same block group overlap normalisation; ≥50% coverage threshold; same EPA v3 boundaries. |
| Census source | `tidycensus::get_decennial(year = 2000, sumfile = "sf1", geometry = TRUE)` using the 2000 cartographic boundary (cb `*_d00`) files. This matches 2010, where Amber's block groups and the 2010 tracts were also tidycensus cb output. |
| API load | No explicit county loop. With no `county` argument, tidycensus sends one call per state for block groups. That's about 51 calls for tracts + 51 for block groups nationally. |
| DuckDB | A separate file, `data/tract00_water_system_db.duckdb`. Water system tables (CWS + NTNC, CONUS/AK/HI) are copied from the 2010 DB attached read-only. The 2010 DB is never written to. A leftover 2010 table name fails loudly instead of silently mixing vintages. |
| Code | `code/weight_contam_flow/_config.R` reads `CENSUS_VINTAGE` (default `"2000"` on this branch for convenience; **must go back to `"2010"` before merging**) and sets the table suffix (`10`/`00`), DB path, output suffix (`""`/`_tr2000`), and whether OneDrive writes are allowed. Scripts 00–03 source it. With the default flipped back, `main` runs as 2010 exactly as before. |
| Outputs (this piece) | `data/results/weighted_tract_level_ucmr_contam_wide_tr2000.csv` (+ the PWS-level `_tr2000` CSV 03 also writes) and SAS `outlib.wtd_tract_ucmr_contam_tr2000` (coverage ≥ 0.5; shortened because SAS names max out at 32 characters). Column names unchanged (`tract_geoid` etc.). **No OneDrive writes from R for 2000** until reviewed. |
| Worktree data | `data/` (11 GB, gitignored) is a directory junction to the main checkout's `data/`. Every new file has a `00` / `_tr2000` name so nothing from 2010 is overwritten. |

## One-time setup (in the worktree)

1. **Link `data/`** (PowerShell or cmd, from anywhere):

   ```
   cmd /c mklink /J "C:\git\epa_water_stuff\.claude\worktrees\tract2000\data" "C:\git\epa_water_stuff\data"
   ```

   > ⚠️ **Before removing this worktree**, delete the junction with
   > `cmd /c rmdir "C:\git\epa_water_stuff\.claude\worktrees\tract2000\data"`.
   > That removes only the link. Never `rm -rf` / `Remove-Item -Recurse` the
   > worktree while the junction exists: some tools follow junctions and would
   > delete the real 11 GB `data/` folder.

2. **R**: open R 4.5.2 (matches `renv.lock`) with the working directory set to the
   worktree root. `.Rprofile` was copied in so renv activates. Run
   `renv::restore()` once; it links packages from the global renv cache.

3. **Check `here`** resolves to the worktree, not the main checkout:
   `here::dr_here()` should report `.../.claude/worktrees/tract2000`.

4. **Census API key**: RStudio picks it up from your home `.Renviron`. From
   `Rscript`, load it first:
   `readRenviron("C:/Users/js5466/OneDrive - Drexel University/Documents/.Renviron")`.
   `00_convert_to_geoparquet.R` stops early if it's missing.

## Run order

On this branch `_config.R` defaults to `"2000"`, so nothing needs setting. Every
script prints `Census vintage 2000 | DuckDB: data/tract00_water_system_db.duckdb | ...`
when it loads the config. If it says 2010, stop.

> **Before merging into `main`:** flip the default in `_config.R` back to `"2010"`.

| Step | Script | Notes |
|---|---|---|
| 0 | `00_convert_to_geoparquet.R` | Pulls 2000 tracts **and** block groups. Caches each state under `data/source_data/census_boundaries/{tracts,block_groups}/by_state_00/`, so re-running resumes. Writes `tract00_national.parquet`, `bg00_national.parquet`. |
| ✓ | `checks/check_tr2000_build.R` §1–2 | Population totals (281,421,906), tract = sum of block groups, ID lengths, tract code ranges. |
| 1 | `01_ingest_shapefiles_duckdb.R` | CONUS block groups + tracts → new DB. Skips water systems for 2000. |
| 1 | `01_ingest_AK_HI_duckdb.R` | AK & HI block groups + tracts. |
| 1d | `01d_copy_water_tables.R` | Copies the 6 water system tables from the 2010 DB (close any 2010 R sessions first). **Skip `01c`**, which only runs for 2010. |
| 2 | `02_intersect_census_pws.R` | The long one: all spatial intersections. |
| ✓ | `checks/check_tr2000_build.R` §3 | UCMR systems matched vs 2010, block group weight sums. |
| 3 | `03_add_population_weights.R` | Weights + `_tr2000` CSVs in `data/results/`. |
| ✓ | `checks/check_tr2000_build.R` §4–5 | 2000 vs 2010: served pop per PWS, coverage, national means, Delaware. |
| SAS | `save_sas_files_tr2000.sas` | After review. Writes the `_tr2000` SAS dataset to the shared folder. |

### Covariates

2000 covariates go under `data/covariates_tr2000/` (`covariate_dir` in `_config.R`), not
`data/covariates/`. `05` reads every CSV under its covariate folder, and `data/` is shared with
`main`, so a 2000 file in `data/covariates/` would get pulled into the 2010 run.

| Step | Script | Notes |
|---|---|---|
| ACS | `code/covariates_prep/get_acs_measures.R` | **2005–2009 5-year ACS** (`year = 2009`), the last release on 2000 tract boundaries, so no crosswalk. Same variables as 2010; median household income is in 2009 dollars. Land area for density from `tigris::tracts(year = 2000)` (`ALAND00`). Needs the Census API key. Writes `data/covariates_tr2000/acs5_2009/acs_2009_covariates_tr2000.csv`. |
| ✓ | `checks/check_tr2000_build.R` §6 | ACS tract IDs vs the build's tracts, total population, missing values, population-weighted means vs 2006–2010. |
| Smoking | `code/covariates_prep/clean_smoking_prevalence_estimates.R` | County names are still matched to 2010 TIGER counties (the paper's counties are 2010-era), then re-keyed to 2000 county FIPS. Four 2000 counties that were gone by 2010 take their successor's estimate: Clifton Forge city VA 51560 → Alleghany 51005; AK 02201 → 02198, 02232 → 02230, 02280 → 02275 (each AK area's successors share one estimate in the paper). Writes `data/covariates_tr2000/smoking_prevalence/clean_county_smoking_estimates_tr2000.csv` with `GEOID00` / `STATEFP00` as the county key. |
| ✓ | `checks/check_tr2000_build.R` §7 | Every build tract's county has an estimate; prints the four re-keyed counties. |
| PM2.5 | `code/covariates_prep/crosswalk_pm25_tract00.R` | 2008 annual means on 2010 tracts (`data/covariates/pm25_downscaler/pm25_2008_tract10.csv`) moved to 2000 tracts with the HEAT study's population-weighted crosswalk (`w_avg`, copied once from `prepare_heat_study_dat/data_prep/geo/` to `data/source_data/crosswalks/xwalk_tract10_tract00_pop.parquet`). Same reweighting as HEAT's `02_reweight_aq_values.R`: `sum(x * w_avg) / sum(w_avg where x isn't missing)`. Writes `data/covariates_tr2000/pm25_downscaler/pm25_2008_tract00.csv` (`GEOID00`, `mean_pm25_value`, `mean_pm25_sd`, `pm25_w_coverage`). CONUS only, as in 2010. |
| ✓ | `checks/check_tr2000_build.R` §8 | CONUS tracts with a value (64,965 of 64,999), same-ID tracts unchanged vs 2010, population-weighted mean (11.06 vs 11.01 µg/m³). |
| Tree canopy | `code/covariates_prep/mlrc_land_cover/01_combine_2008_tree_canopy.R` | Needs the shared drive. CONUS: HEAT's `mrlc/data/tract00_zonal_stats/tree_canopy` (zonal means computed on 2000 tracts; 64,878 tracts per year), filtered to 2008; `valid_frac` dropped to match the 2010 columns. AK / HI: the same 2008 USFS rasters as 2010 (`00_get_alaska_hi_tree_can.R`, unchanged), zonal means on `tigris::tracts(year = 2000)`. Writes `data/covariates_tr2000/mlrc_land_cover/tract00_tree_canopy_08.csv` (`GEOID00`, `tree_can`, `measure`, `year`, `st_fips`). |
| ✓ | `checks/check_tr2000_build.R` §9 | Build tracts with no row / no value by region, population-weighted mean vs 2010, same-ID tract agreement. The 121 CONUS tracts missing from HEAT's zonal stats all have zero population. |
| Arsenic / TTHM | `code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R` | Same weighting as `03` (UCMR-system weights, with the #7 duplicate fix) applied to the Six-Year Review PWS medians (`data/covariates/epa_6yr_review/arsenic_tthm_medians.csv`, same for both vintages). Reads the 2000 DuckDB. Writes `data/covariates_tr2000/epa_6yr_review/weighted_tract_level_syr6_contam_wide_tr2000.csv`. Rerun after any change to the block group tables (#8). |
| ✓ | `checks/check_tr2000_build.R` §10 | Same tracts and served population as the 2000 UCMR results; weighted means vs 2010 (arsenic 0.303 vs 0.298, TTHM 28.1 vs 28.0). |

**ACS tracts with no match (decision: leave missing).** The 2005–2009 ACS uses 2009 tract codes,
which differ from the 2000 codes in a few places: new or merged counties (Broomfield CO 08014 from
Boulder / Adams; Clifton Forge VA into Alleghany; the AK reorganisations), recoded tracts with the
same last four digits (several Iowa counties, e.g. Cass `990200` → `190200`; Wilson TX), and a few
splits (Bibb AL, Dubuque IA). 74 build tracts (~265k people) have no ACS match; after the ≥50%
coverage filter that's **29 of 47,738 tracts (0.06%, ~126k people)**, which get missing ACS values.
Not recoded because it's negligible for a national analysis. Note this in the 2000 data dictionary.

**PM2.5 is crosswalked, not native.** Unlike ACS, smoking and (planned) tree canopy, the 2008
downscaler output is only on 2010 tracts, so it is moved onto 2000 tracts with the HEAT study's
population-weighted crosswalk. Say this in the methods. The HEAT study's own 2000-tract file
(`seasonal_aq_covars_00tract.parquet`) wasn't used because it only has astronomical winter and summer
means, while this dataset uses the full-year 2008 mean. 34 CONUS tracts get no value (every 2010 piece
lacks downscaler data); 111 have partial coverage (`pm25_w_coverage` < 1, mostly tiny slivers).

`00b_prepare_ucmr_dat.R` isn't needed: 03 used to read its output but never used it,
so that read was dropped.

## Changes to existing scripts (2010 behaviour unchanged)

- `00`: state-by-state cached pull helper with retries. Adds block groups for 2000.
- `01`, `01_AK_HI`: read the vintage's tract/block group files. Table names use `{vint}`. Water-system ingest only for 2010.
- `01c`: stops unless vintage is 2010.
- `02`: all table names use `{vint}`.
- `03`: table/column names use `{vint}` (block group / tract area columns are renamed
  internally to `block_group_area` / `tract_area`; neither reaches the outputs).
  Output names use the suffix. OneDrive writes are gated by `write_shared_outputs`.
  The unused `pws_dat` read was removed.
  **Duplicate-PWSID fix:** six PWSIDs have identical repeated rows in the water tables
  (01's `st_union` fix keeps every row), which inflated block-group weights. `03` now
  drops exact repeats (`bg_pws_dedup`) before summing, and de-duplicates
  `water_sys_pop_served`. The delivered 2010 data has this bug: see
  [issue #7](https://github.com/joesimeone/epa_water_stuff/issues/7).
- `_config.R`: adds `covariate_dir` (`data/covariates` for 2010, `data/covariates_tr2000` for 2000).
- `covariates_prep/get_acs_measures.R` (renamed from `get_tract10_acs_measures.R`): ACS year (2010 / 2009), TIGER land-area columns and
  output folder follow the vintage. The 2010 output path and columns are unchanged.
- `covariates_prep/clean_smoking_prevalence_estimates.R`: output folder / name follow the vintage; 2000
  re-keys to 2000 county FIPS. **Weld County fix (changes 2010 output):** combined county groups were
  split into 4 fixed columns, which dropped the 5th county of the Adams/Boulder/Broomfield/Jefferson/Weld,
  CO group. Now uses `separate_longer_delim()`. Re-running for 2010 gives the same 3,142 rows plus
  Weld County (08123, 19.1). In the delivered 2010 dataset, all 68 Weld County tracts have no
  smoking value (the only missing smoking values in the file).
- `epa_6yr_treview/derive_tract_weighted_syr_estimates.R`: table / column / output names follow the
  vintage, the OneDrive path uses `shared_dir`, and the unused `pws_dat` read is gone (as in `03`).
  **Duplicate-PWSID fix (#7, changes 2010 output):** it now drops exact duplicate block group × PWSID
  rows and sums pieces per block group × PWSID before weighting, and de-duplicates the tract join,
  matching `03`. A 2010 re-run (to scratch) differs from the delivered 2010 file in exactly 76 of
  67,102 tracts, all touched by the six duplicated PWSIDs (served population drops; TTHM barely moves).

## Parked for later pieces

- **Missed block group intersections (decision pending)**: DuckDB's `SPATIAL_JOIN` in `02` drops some
  real block group × PWS intersections (~1% of pairs in the 2000 build, ~2% in 2010). Proposed fix and
  tested query in [issue #8](https://github.com/joesimeone/epa_water_stuff/issues/8). Decide before
  delivering the 2000 results.

- **Covariates** (NDVI): answer pending. ACS, smoking, PM2.5 and tree canopy are set up (see Covariates above).
- **05 smoking join**: 05 renames the county key with `rename(co_geoid = GEOID10)`. The 2000 smoking file's
  key is `GEOID00`, so use `GEOID{vint}` there.
- **05 tract-type filters**: the 98xxxx / 99xxxx ranges are 2010 conventions. Set the 2000
  filters from the code-range table in the checks §2. That table shows they **don't carry over**:
  in 2000, 99xxxx is 1,551 tracts / 6.3M people and 98xxxx is 1,351 tracts / 5.3M people (nearly
  all populated), while the 122 zero-population water tracts are coded `000000`. Applying the 2010
  filters to 2000 would drop ~11.6M people.
- **05 file names (overwrite risk)**: 05 hardcodes its input (`weighted_tract_level_ucmr_contam_wide.csv`)
  and output (`ucmr_tract_exposure_covariates.csv`) with no vintage suffix. `data/` is a junction to the
  main checkout, so running 05 for 2000 as-is would overwrite the 2010 covariates CSV, and
  `save_sas_files.sas` / `save_sas_files_tst.sas` would then push it over the 2010 SAS dataset on
  OneDrive. Source `_config.R` and add `{out_sfx}` to both before running 05 for 2000.
- **04 (Shiny long files)** and the **covariate-joined final file + its data dictionary**.
