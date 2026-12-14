# 2010 dataset v2: what changed from v1

**v1** is the 2010 tract dataset already delivered: the CSVs and SAS datasets in the shared OneDrive
folder, the local `data/results/` files without a suffix, and `data/tract_water_system_db.duckdb`. These
are frozen. The code on `main` up to delivery made them.

**v2** is the same dataset with the bug fixes below. Every v2 file has a `_v2` name and sits next to
its v1 file. The pipeline (`_config.R`) always builds v2 for 2010 and never writes a v1 file.

Status: **R pipeline run (December 2026); SAS datasets written to the shared folder 2026-12-14.**

| File | v1 rows | v2 rows |
|---|---|---|
| `weighted_tract_level_ucmr_contam_wide` | 67,102 | 67,278 |
| `weighted_pws_level_ucmr_contam_wide` | 10,639 | 10,648 |
| `ucmr_tract_exposure_covariates` (coverage ≥ 0.5) | 53,122 | 53,862 |

## v1 vs v2: which to use, and how to get each

| | v1 (delivered) | v2 (fixed) |
|---|---|---|
| Git tag | `2010-v1` (`a357db7`, `main` at delivery) | `2010-v2` |
| DuckDB | `data/tract_water_system_db.duckdb` | `data/tract_water_system_db_v2.duckdb` |
| File names | no suffix | `_v2` (SAS: short names, see below) |
| Rebuild | `git checkout 2010-v1`, then run that code | current code, default settings |

Use v2 for new analyses. v1 stays only so results already made from it can be reproduced. The current
code has no v1 switch: to rebuild v1, check out the `2010-v1` tag. Both versions' files sit side by
side, so nothing has to be moved to switch between them in an analysis, only the file name changed.

`_config.R` picks the census year, not the version:

```r
# 2010 v2: the default, nothing to set
Sys.setenv(CENSUS_VINTAGE = "2000")  # the _tr2000 build; once per R session
```

The check scripts set the year themselves (`check_2010_v2.R` → 2010, `check_tr2000_build.R` and
`check_tract_pairs_sf.R` → 2000), and that setting stays for the rest of the R session.

## Fixes in v2

| Fix | What was wrong in v1 | Effect |
|---|---|---|
| [#7](https://github.com/joesimeone/epa_water_stuff/issues/7) duplicate PWSIDs | Six PWSIDs have identical repeated rows in the water system tables, which inflated their block group weights. | `03` and the arsenic / TTHM script drop the exact repeats. In v1 this changed 76 tracts' served population. |
| [#8](https://github.com/joesimeone/epa_water_stuff/issues/8) missed block group intersections | DuckDB's `SPATIAL_JOIN` silently dropped ~1.9% of block group × water system pairs (6,146 of 325,524). | Block group pairs now come from the tract intersections. Served population and coverage go up in ~3,000 tracts; ~650 tracts likely pass the 50% threshold; ~20 systems return to the PWS output. |
| Weld County smoking | Splitting combined county groups into 4 fixed columns dropped Weld County, CO (08123), the 5th county of its group. | All 68 Weld County tracts now have a smoking value (19.1). |
| UCMR 5 column names | The delivered combined file has `fts62_5_5_…`, `pfba_5_5_…`, `pfhxa_5_5_…`, `pfpea_5_5_…` (the rename ran twice). | v2 has `fts62_5_…` etc. The rename can't double any more. |

Not fixed in v2: issue #6 (UCMR vs boundary vs Six-Year Review discrepancies).

The v1 → v2 numbers above come from the issues. `checks/check_2010_v2.R` gives the exact ones after
the run.

## Files

| v1 | v2 |
|---|---|
| `data/tract_water_system_db.duckdb` | `data/tract_water_system_db_v2.duckdb` (a copy with the block group tables rebuilt) |
| `data/results/weighted_tract_level_ucmr_contam_wide.csv` | `…_wide_v2.csv` |
| `data/results/weighted_pws_level_ucmr_contam_wide.csv` | `…_wide_v2.csv` |
| `data/covariates/epa_6yr_review/weighted_tract_level_syr6_contam_wide.csv` | `…_wide_v2.csv` |
| `data/covariates/smoking_prevalence/clean_county_smoking_estimates.csv` | `…_estimates_v2.csv` |
| `data/results/ucmr_tract_exposure_covariates.csv` | `…_covariates_v2.csv` |
| `data/results/weighted_{tract,pws}_level_long.parquet` (04) | `…_long_v2.parquet` |
| SAS `weighted_tract_level_ucmr_contam` | `wtd_tract_ucmr_contam_v2` |
| SAS `weighted_pws_level_ucmr_contam` | `wtd_pws_ucmr_contam_v2` |
| SAS `ucmr_tract_exposure_covariates` | `ucmr_tract_exp_covars_v2` |

SAS names max out at 32 characters, and `weighted_tract_level_ucmr_contam` is exactly 32, so v2 uses
short names (the same pattern as the `_tr2000` datasets).

Column types in SAS: v1's CSVs wrote missing values as `NA`, so `proc import` read 137 of the tract
file's contaminant columns (and 45 PWS columns) as text. v2's `03` writes blanks, so they're numeric.
In the PWS file, `capture_rate` is now missing (not `Inf`) for the 24 systems that report 0 population
served; their `inclusion_flag` is still `yes`, as in v1. SAS also cuts six PWS column names to 32
characters (e.g. `pfospfoa_5_sumpwsmax_weighted_su`), the same as v1.

Unchanged and shared by v1 and v2: ACS (`acs5_2010/`), tree canopy, NDVI and PM2.5. `05` reads exactly
the files listed in `covariate_files` in `_config.R`, so the v1 arsenic / TTHM and smoking files are
never picked up.

## Run order (2010 v2)

In a fresh R session (2010 is the default, so nothing to set), with **no other R session holding
either 2010 DB open**.

| Step | Script | Notes |
|---|---|---|
| 1 | `code/weight_contam_flow/02a_reset_block_group_tables.R` | Copies the v1 DB to `tract_water_system_db_v2.duckdb` (~5.5 GB), then drops its block group tables. |
| 2 | `code/weight_contam_flow/02_intersect_census_pws.R` | Rebuilds the 6 block group tables and the 2 `weighting.us_bg10_*` tables. Tract tables are reused. |
| ✓ | `checks/check_2010_v2.R` §1 | No v1 pair lost; tract tables identical; pairs added. |
| 3 | `code/weight_contam_flow/03_add_population_weights.R` | `_v2` CSVs. No OneDrive writes (`write_shared_outputs = FALSE`). |
| ✓ | `checks/check_2010_v2.R` §2 | Tracts entering / leaving the dataset, coverage changes, national means. |
| 4 | `code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R` | `_v2` arsenic / TTHM. |
| ✓ | `checks/check_2010_v2.R` §3 | |
| 5 | `code/covariates_prep/clean_smoking_prevalence_estimates.R` | `_v2` smoking with Weld County. |
| ✓ | `checks/check_2010_v2.R` §4 | v2 = v1 + 08123. |
| 6 | `code/weight_contam_flow/05_combine_covars.R` | `ucmr_tract_exposure_covariates_v2.csv`. |
| ✓ | `checks/check_2010_v2.R` §5 | Same columns as v1 apart from the `_5` names. |
| 7 | `code/weight_contam_flow/04_tidy_results_data.R` | Optional: `_v2` long parquet files for the Shiny app. |
| SAS | `code/weight_contam_flow/save_sas_files_v2.sas` | After review. Writes the three `_v2` SAS datasets next to v1. |

The 2000 build gets the #8 fix the same way (steps 1–6 with `CENSUS_VINTAGE = "2000"`; step 1 only drops
tables, step 5 isn't needed). Its files keep their `_tr2000` names: no 2000 version was ever delivered.

## Still open

- SAS: run `save_sas_files_v2.sas` (and `save_sas_files_tr2000.sas`) after review.
- After review: turn on `write_shared_outputs` if the v2 CSVs should go to OneDrive too, and tell
  Anneclaire what changed.

Done: the `sf` check of the tract tables (`checks/check_tract_pairs_sf.R`: 0 missing, 0 extra pairs in
MS, TX and CA for both years); the data dictionary (`_5` names; `measure`, `tract_code`, `tract_type`;
the 2000-only `aland00`, `statefp00`, `pm25_w_coverage`); git tags `2010-v1` and `2010-v2`.
