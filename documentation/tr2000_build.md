# 2000 Census Tract Build

> **Changed 2026-12-17:** tract averages now leave out systems with no value, and there are two final
> datasets, one per coverage cutoff: `_tr2000_cut50` (48,096 tracts) and `_tr2000_cut70` (43,934). The
> old ≥50% coverage filter is gone. Run `03`, the arsenic / TTHM script and `05` once per cutoff
> (`COVERAGE_CUTOFF` = 50, then 70), then `checks/check_cutoff_datasets.R`. Details are in
> [v2_changes.md](v2_changes.md), "Unmeasured systems and the coverage cutoff". Where the text below
> mentions the ≥50% coverage filter, 48,126 tracts, or tract files and SAS datasets with no cutoff in
> the name, it describes the build before this change.

Rebuilds the weighted tract-level UCMR contaminant dataset on **2000** census
block groups and tracts instead of 2010. Everything else in the method is
unchanged. This doc records what was decided, how to run it, and what's parked
for later pieces.

Status: **done.** Built on the `tract2000` branch in a worktree; merged into `main` (PR #9), and the
worktree is removed. SAS datasets written to the shared folder 2026-12-14, then rewritten for the coverage
cutoff 2026-12-22 (`wtd_tract_ucmr_tr2000_cut50` / `_cut70`, `ucmr_tract_covars_tr2000_cut50` / `_cut70`,
`tract_ucmr_measured_tr2000`). The 12-14 datasets are in the shared folder's `archive` sub-folder.

## Decisions

| Topic | Decision |
|---|---|
| Purpose | The final file links to data already keyed on 2000 tracts, so every column must be on 2000 tract IDs. |
| Approach | Full native rebuild: 2000 block groups + tracts with 2000 SF1 population (`P001001`), re-intersected with water systems and re-weighted. No 2010→2000 crosswalk of results. |
| Method | Identical to 2010: AK & HI included; same projections (5070 / 3338 / 3759); UCMR-only denominators; NTNCs excluded from weights; same block group overlap normalisation; ≥50% coverage threshold; same EPA v3 boundaries. |
| Census source | `tidycensus::get_decennial(year = 2000, sumfile = "sf1", geometry = TRUE)` using the 2000 cartographic boundary (cb `*_d00`) files. This matches 2010, where Amber's block groups and the 2010 tracts were also tidycensus cb output. |
| API load | No explicit county loop. With no `county` argument, tidycensus sends one call per state for block groups. That's about 51 calls for tracts + 51 for block groups nationally. |
| DuckDB | A separate file, `data/tract00_water_system_db.duckdb`. Water system tables (CWS + NTNC, CONUS/AK/HI) are copied from the delivered 2010 (v1) DB attached read-only. The v1 DB is never written to; 2010 v2 runs on its own copy, `data/tract_water_system_db_v2.duckdb` (see `documentation/v2_changes.md`). A leftover 2010 table name fails loudly instead of silently mixing vintages. |
| Code | `code/weight_contam_flow/_config.R` reads `CENSUS_VINTAGE` (default `"2010"`; set `"2000"` for this build) and sets the table suffix (`10`/`00`), DB path, output suffix (`_v2`/`_tr2000`), the exact covariate files 05 reads, and whether OneDrive writes are allowed (off for both until reviewed). Scripts 00–05 source it. With no setting, scripts build 2010 v2. |
| Outputs (this piece) | `data/results/weighted_tract_level_ucmr_contam_wide_tr2000.csv` (+ the PWS-level `_tr2000` CSV 03 also writes) and SAS `outlib.wtd_tract_ucmr_contam_tr2000` (coverage ≥ 0.5; shortened because SAS names max out at 32 characters). Column names unchanged (`tract_geoid` etc.). **No OneDrive writes from R for 2000** until reviewed. |
| Worktree data | While the build ran in the worktree, its `data/` (11 GB, gitignored) was a directory junction to the main checkout's `data/`. Every new file has a `00` / `_tr2000` / `_v2` name so no delivered 2010 file is overwritten. |

## Covariates: how each was made for 2000 vs 2010

Both vintages have the same covariates, measured for the same years (2008, or the ACS period
around it). The 2000 build gets each one onto 2000 tracts in one of three ways: rebuilt with the
same method, computed natively on 2000 tracts, or moved from 2010 tracts. Details and checks are
in the run order below.

| Covariate | 2010 tracts (v2) | 2000 tracts | How the 2000 version was made |
|---|---|---|---|
| **UCMR contaminants** (the exposures) | Weighted by 2010 block group population | Weighted by 2000 block group population (SF1 2000), with every water system intersected again against 2000 block groups and tracts | **Rebuilt from scratch**, same method. Includes the #7 and #8 fixes. |
| **Arsenic / TTHM** (Six-Year Review) | PWS medians weighted to 2010 tracts, same weights as UCMR | Same PWS medians, weighted to 2000 tracts | **Rebuilt from scratch**, same method. |
| **ACS** (race/ethnicity, poverty, median household income, education, population density) | 2006–2010 5-year ACS; land area from 2010 TIGER (`ALAND10`) | **2005–2009** 5-year ACS, the last release on 2000 tract boundaries; land area from 2000 TIGER (`ALAND00`) | **Native**, no crosswalk. Same variables. Median household income is in **2009 dollars**, not 2010. 29 covered tracts (0.06%) have no ACS match because their tract codes changed by 2009; they're left missing. |
| **Tree canopy** (2008) | Zonal means on 2010 tracts | Zonal means on 2000 tracts. CONUS: HEAT's 2000-tract zonal stats, 2008. AK/HI: the same 2008 USFS rasters as 2010. | **Native.** Recomputed zonally. |
| **NDVI** (2008, Landsat 5 + 7, water-masked) | Google Earth Engine zonal stats on 2010 tracts | Google Earth Engine zonal stats on 2000 tracts, same settings | **Native.** Recomputed zonally. Same-ID tracts match 2010 at r = 0.998. |
| **Smoking prevalence** (county, Dwyer-Lindgren et al.) | County estimates keyed to 2010 county FIPS | The same estimates, re-keyed to 2000 county FIPS | **Same values, re-keyed.** Four 2000 counties that no longer existed by 2010 take their successor's value: Clifton Forge city, VA → Alleghany, plus three Alaska areas. The Weld County fix is in both vintages. |
| **PM2.5** (2008 annual mean, EPA downscaler) | Daily downscaler estimates averaged per 2010 tract | 2010 tract values moved to 2000 tracts with the HEAT population-weighted crosswalk | **Crosswalked, not native.** The downscaler output only exists on 2010 tracts. CONUS only; 34 tracts get no value. Adds `pm25_w_coverage`. |

Columns differ from 2010 only by `aland00` / `statefp00` (for `aland10` / `statefp10`) and the extra
`pm25_w_coverage`. For methods text: say that PM2.5 is crosswalked and income is in 2009 dollars.

## One-time setup (in the worktree)

These steps were for the `tract2000` worktree, now removed. On `main`, run from the main checkout:
only steps 2 and 4 apply, and `here` resolves to `C:/git/epa_water_stuff`.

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

`_config.R` defaults to `"2010"`, so set the vintage first, once per R session:

```r
Sys.setenv(CENSUS_VINTAGE = "2000")
```

Every
script prints `Census vintage 2000 | DuckDB: data/tract00_water_system_db.duckdb | ...`
when it loads the config. If it says 2010, stop.

| Step | Script | Notes |
|---|---|---|
| 0 | `00_convert_to_geoparquet.R` | Pulls 2000 tracts **and** block groups. Caches each state under `data/source_data/census_boundaries/{tracts,block_groups}/by_state_00/`, so re-running resumes. Writes `tract00_national.parquet`, `bg00_national.parquet`. |
| ✓ | `checks/check_tr2000_build.R` §1–2 | Population totals (281,421,906), tract = sum of block groups, ID lengths, tract code ranges. |
| 1 | `01_ingest_shapefiles_duckdb.R` | CONUS block groups + tracts → new DB. Skips water systems for 2000. |
| 1 | `01_ingest_AK_HI_duckdb.R` | AK & HI block groups + tracts. |
| 1d | `01d_copy_water_tables.R` | Copies the 6 water system tables from the 2010 DB (close any 2010 R sessions first). **Skip `01c`**, which only runs for 2010. |
| 2a | `02a_reset_block_group_tables.R` | Only when re-running for the issue #8 fix on a DB that already has block group tables. Drops the 6 block group tables and the 2 `weighting.us_bg*` tables; keeps the tract tables. For 2010 it first copies the v1 DB to the v2 file. Close any R session with the DB open first. |
| 2 | `02_intersect_census_pws.R` | The long one: all spatial intersections. Builds only missing tables; block group pairs come from the tract intersections (#8), so tract tables go first. Combined `weighting.*` tables are rebuilt when a source was rebuilt. |
| ✓ | `checks/check_tr2000_build.R` §3 | UCMR systems matched vs 2010, block group weight sums. |
| 3 | `03_add_population_weights.R` | Weights + `_tr2000` CSVs in `data/results/`. |
| ✓ | `checks/check_tr2000_build.R` §4–5 | 2000 vs 2010: served pop per PWS, coverage, national means, Delaware. |
| 5 | `05_combine_covars.R` | After all covariates below. Joins them onto the ≥50% coverage tracts. Writes `data/results/ucmr_tract_exposure_covariates_tr2000.csv` (48,126 tracts × 180 columns; 211.4M people). |
| ✓ | `checks/check_tr2000_build.R` §12 | Combined file vs the delivered 2010 file: columns, missing shares and population-weighted means per covariate. |
| SAS | `save_sas_files_tr2000.sas` | After review. Writes two `_tr2000` SAS datasets to the shared folder: the weighted contaminants (`wtd_tract_ucmr_contam_tr2000`) and the combined file (`ucmr_tract_exp_covars_tr2000`). **Done 2026-12-14**, both 48,126 tracts; they match their CSVs. 03 writes missing values as blanks, so the contaminant columns are numeric in SAS (in the delivered 2010 v1 datasets they're text, because v1's CSVs have `NA`). |
| ✓ | `checks/check_sas_tract_outputs.R` | After both SAS scripts (2000 and 2010 v2). Reads the four tract SAS datasets back and checks them against their CSVs (rows, columns, types, every value, IDs), checks value ranges and states, checks the combined file against the weighted file, and compares 2000 with 2010. Prints pass / noted / fail and stops if anything fails. |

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
| ✓ | `checks/check_tr2000_build.R` §10 | Same tracts and served population as the 2000 UCMR results; weighted means vs 2010 (arsenic 0.302 vs 0.296, TTHM 28.1 vs 27.9, against 2010 v2). |
| NDVI (1) | `code/covariates_prep/ndvi/export_tracts_for_gee.R` | Writes `data/covariates_tr2000/ndvi/gee_upload/gee_tract00_national.zip` (the build's 2000 tracts with `GISJOIN` / `GEOID`; 65,322 with geometry, 121 empty ones left out) and `gee_tract10_watermask_test.zip` (8 test tracts, 2010). Upload both to Earth Engine as table assets. |
| NDVI (2) | `code/covariates_prep/ndvi/gee_check_watermask_2010.js` (GEE) | Confirms the water-mask step behind the delivered 2010 file, which isn't in the original script (`gee_tract_ndvi_2008.js`). **Done 2026-12-04:** Hansen `datamask == 1` on the per-pixel composite reproduces the delivered values to rounding (~1e-9) in 7 of 8 tracts; one all-water tract is off by 2.6e-5. Without the mask, water-heavy tracts are off by 0.1–0.36. |
| NDVI (3) | `code/covariates_prep/ndvi/gee_tract00_ndvi_2008_watermask.js` (GEE) | 2008 Landsat 5 + 7 NDVI (mean / median / max / obs count) on 2000 tracts, water-masked, same settings as 2010. Native to 2000 tracts (no crosswalk). Exports `tract2000_L5L7C2L2_NDVI_mean_median_max_2008_watermask.csv` to Drive; save it to `data/covariates_tr2000/ndvi/`. **Done:** 65,322 tracts. `05` reads it directly: it rebuilds the tract ID from `GISJOIN` (as for 2010), checks it matches GEE's `GEOID`, and drops `system:index` / `.geo`. |
| ✓ | `checks/check_tr2000_build.R` §11 | Every populated build tract has a value (one 5-person HI tract is missing); same-ID tracts vs 2010: r = 0.998; population-weighted mean NDVI 0.442 vs 0.440. |

**ACS tracts with no match (decision: leave missing).** The 2005–2009 ACS uses 2009 tract codes,
which differ from the 2000 codes in a few places: new or merged counties (Broomfield CO 08014 from
Boulder / Adams; Clifton Forge VA into Alleghany; the AK reorganisations), recoded tracts with the
same last four digits (several Iowa counties, e.g. Cass `990200` → `190200`; Wilson TX), and a few
splits (Bibb AL, Dubuque IA). 74 build tracts (~265k people) have no ACS match; after the ≥50%
coverage filter that's **29 of 48,126 tracts (0.06%, ~126k people)**, which get missing ACS values.
Not recoded because it's negligible for a national analysis. Noted in the data dictionary.

**PM2.5 is crosswalked, not native.** Unlike ACS, smoking, tree canopy and NDVI, the 2008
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

- **Missed block group intersections ([issue #8](https://github.com/joesimeone/epa_water_stuff/issues/8))**:
  fix implemented in `02` (block group pairs from the tract intersections, no `SPATIAL_JOIN`). **Done for
  2000:** 2a → 2 → 3 → arsenic / TTHM → 05 re-run 2026-12-08; all `check_tr2000_build.R` sections re-run
  2026-12-14 against 2010 v2 (numbers above are from that run). The `sf` check of the tract tables
  (`checks/check_tract_pairs_sf.R`) is separate.
- **2010 v2**: see `documentation/v2_changes.md` for the run order and `checks/check_2010_v2.R`.

- **04 (Shiny long files)** for 2000.
- **Data dictionary**: done in the shared `ucmr_tract_analytic_data_dictionary.csv`, which notes the
  `_tr2000` differences (2005–2009 ACS and its gaps, 2009-dollar income, crosswalked PM2.5, 2000-tract
  tree canopy / NDVI, re-keyed smoking, `aland00` / `statefp00`, `pm25_w_coverage`).
- **2010 data dictionary vs the delivered file**: the dictionary lists `fts62_medcws_weighted` etc.
  with no `_5`. The delivered file has `fts62_5_5_…`, `pfba_5_5_…`, `pfhxa_5_5_…`, `pfpea_5_5_…`
  (a double rename from re-running the chunk). 05 now gives `_5`. The delivered file also has
  `measure`, `tract_code` and `tract_type` columns, which aren't in the dictionary; the 2000 file has
  them too, so both vintages have the same layout.

## 05 for 2000 (done)

`05_combine_covars.R` sources `_config.R`. With `CENSUS_VINTAGE = "2010"` it reproduces the delivered
`ucmr_tract_exposure_covariates.csv` exactly (53,122 tracts × 179 columns, every value; tested to
scratch), except the UCMR 5 names come out as `fts62_5` rather than `fts62_5_5`.

- **File names**: reads `weighted_tract_level_ucmr_contam_wide{out_sfx}.csv` and the CSVs under
  `covariate_dir`; writes `ucmr_tract_exposure_covariates{out_sfx}.csv`. The 2010 file can't be
  overwritten by a 2000 run.
- **Tract IDs**: each covariate file's tract ID is found by name (`tract_geoid` / `GEOID` /
  `GEOID{vint}`) instead of by file position; IDs read as character. The smoking key is `GEOID{vint}`.
- **Join spine**: tract covariates are joined onto the contaminant file's tracts instead of onto ACS.
  Starting from ACS gave the 29 tracts with no ACS match no covariates at all; now they're missing
  ACS only. No change for 2010.
- **Tract-type filters**: 2000 flags only `000000` as water (no special land use code). None of
  those tracts pass the coverage filter, so nothing is dropped. The 2010 ranges are unchanged. Using
  them on 2000 would have dropped 836 covered tracts (3.6M people).
- **UCMR 5 rename** is idempotent (no more `_5_5` from re-running it).
- Output columns differ from 2010 only by `aland00`, `statefp00` and the extra `pm25_w_coverage`.
