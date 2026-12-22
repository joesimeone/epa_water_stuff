# Tract-Level UCMR Contaminant Exposure Dataset(s) with Covariates

🤖 Assisted by [Claude Code](https://claude.com/claude-code)

## Overview

These datasets provide census tract-level estimates of drinking water contaminant
exposure from EPA's Unregulated Contaminant Monitoring Rule (UCMR) program,
linked with sociodemographic, environmental, and health-behavior covariates.
Exposure values are population-weighted using areal interpolation between public
water system (PWS) service area boundaries and 2010 census block groups (2000 block groups in the
2000 build).

We applied the following filters:

1. For each individual contaminant, at least 50% (or 70%, in the `_cut70` files) of the tract population was served by a water system sampled for that contaminant. If this criterion was not met, the contaminant value was set to NA.
1. If all sampled contaminants were set to NA, the tract was removed from the dataset.
1. Additionally, we removed special land use tracts and water tracts for both the 2000 and 2010 vintages.

After filters, the number of tracts in each finished dataset:

| Build | Tracts before filters | Finished, 50% cutoff | Finished, 70% cutoff | Old method (before December 2026) |
|---|---|---|---|---|
| 2010 v2 | 67,278 | 53,841 | 49,057 | 53,862 |
| 2000 | 60,200 | 48,096 | 43,934 | 48,126 |



The final analysis-ready dataset is produced by `code/weight_contam_flow/05_combine_covars.R`. Additional SAS datasets
are written with `code/weight_contam_flow/save_sas_files_v2.sas` & `code/weight_contam_flow/save_sas_files_tr2000.sas`. Re-deriving estimates with these pipelines relies on renv, re-downloading source data and setting defaults in `code/weight_contam_flow/_config.R` depending on whether you 
want 2000 or 2010 tracts.

## Versions and census years

Datasets were created at the 2000 and 2010 tract vintage using 50% and 70% [population cutpoints](#coverage-cutoff-and-what-the-detect-flags-mean). Cut points require that at least 50% of a tract's population was served by a community water system that was sampled for a given contaminant. Detection flags (`*_detect`) and **measured_share** datasets can be used to understand why certain tracts and contaminants were included or excluded under different criteria.

| Tract Vintage | Files |
|-------|-------|
| ~~2010 v1~~ | ~~no suffix (e.g. `ucmr_tract_exposure_covariates.csv`)~~ |
| 2010 v2 | `ucmr_tract_exposure_covariates_v2_cut50.csv` / `_cut70.csv` and `tract_level_ucmr_measured_share_v2.csv` (SAS: `ucmr_tract_covars_v2_cut50` / `_cut70`, `tract_ucmr_measured_v2`) |
| 2000 | `ucmr_tract_exposure_covariates_tr2000_cut50.csv` / `_cut70.csv` and `tract_level_ucmr_measured_share_tr2000.csv` (SAS: `ucmr_tract_covars_tr2000_cut50` / `_cut70`, `tract_ucmr_measured_tr2000`) |


Additional information on the **clean finished datasets** and the accompanying **measured share** datasets is available below. 


## Pipeline Summary

Code used to implement tract-public water system intersections and population re-weighted contaminant values can be seen below.

| Step | Script | Purpose |
|------|--------|---------|
| 0a | `00_convert_to_geoparquet.R` | Convert spatial inputs to geoparquet for DuckDB |
| 1 | `01_ingest_shapefiles_duckdb.R`, `01_ingest_AK_HI_duckdb.R`, `01c_ingest_ntncs.R` | Load census and PWS shapefiles into DuckDB |
| 2 | `02_intersect_census_pws.R` | Compute geometric intersection of census block groups and PWS boundaries in DuckDB |
| 2a | `02a_reset_block_group_tables.R` | Only for a rebuild after the #8 fix: copies the 2010 v1 DB to its `_v2` file (2010) and drops the block group tables so `02` rebuilds them from the tract intersections. Run before `02`. |
| 3 | `03_add_population_weights.R` | Areal interpolation, population weighting and the coverage cutoff (see details below); writes `weighted_tract_level_ucmr_contam_wide{_v2_cut50,…}.csv` and `tract_level_ucmr_measured_share{_v2,_tr2000}.csv` |
| 4 | `04_tidy_results_data.R` | Pivot weighted data to long format; add contaminant group labels and state crosswalks (Used for Shiny app out of project) |
| 5 | `05_combine_covars.R` | Drop tracts with no UCMR estimate left after the cutoff and apply the tract-type filters; join tract- and county-level covariates; produce the final analysis dataset |

## Weighting Methodology (Script 03)

Population exposure estimates are constructed through areal interpolation:

1. **Block group overlap weights** — For each block group that intersects a PWS
   boundary, compute `overlap_area / block_group_total_area`. If weights within
   a block group sum to more than 1 (multiple overlapping systems), normalize so
   they sum to 1.
2. **Weighted population** — Multiply block group population by its normalized
   weight to estimate the population served within each tract-by-PWS intersection.
3. **Tract average, for each contaminant separately** — Average the median (and
   max) PWS-level values over only the systems **with a value** for that
   contaminant, weighting each by the people it serves in the tract (`bg_wgt_pop`):

   ```
   people_measured = sum(bg_wgt_pop of systems with a value)
   estimate        = sum(value * bg_wgt_pop of those systems) / people_measured
   ```

4. **Coverage cutoff** — Keep the estimate only if `people_measured /
   tract_total_pop` is at least 50% (`_cut50` files) or 70% (`_cut70` files).
   Otherwise it's missing. The shares are in the measured-share file (below).
5. **Detection flags** — Binary per-contaminant flags indicating whether *any*
   PWS serving a tract had a detection (`1 = any detection`, `0 = no detection`,
   `NA = no data`).

The same average and cutoff are used for arsenic and TTHM (6-year review).


## Coverage cutoff and what the detect flags mean

Detection flags and contaminant columns can be interpreted as follows: 

| Flag    | Estimate | Meaning                                                                                   |
|---------|----------|-------------------------------------------------------------------------------------------|
| Missing | Missing  | Not sampled: no water system in the tract has data for this contaminant                   |
| 0       | Present  | Not detected, and at least 50% of the tract population was sampled                        |
| 1       | Present  | Detected, and at least 50% of the tract population was sampled                            |
| 0       | Missing  | Not detected in the systems sampled, but less than 50% of the tract population was sampled |
| 1       | Missing  | Detected in at least one system, but less than 50% of the tract population was sampled     |

(In the `_cut70` files, read 50% as 70%.)

For example, let's examine the DCPA contaminant sampled during UCMR round 1. We can get this by joining `ucmr_tract_exposure_covariates_v2_cut50.csv` to `tract_level_ucmr_measured_share_v2.csv` on `tract_geoid`:

| Tract | `dcpa_detectcws` | `dcpa_medcws_weighted` | `dcpa_medpws_share` | `dcpa_medpws_systems` | Tracts like this |
|---|---|---|---|---|---|
| `51810045809` | Missing | Missing | 0 | 0 | 7,824 |
| `45041000102` | 0 | 0.00534 | 0.892 | 2 | 39,121 |
| `06067008010` | 1 | 0.01916 | 0.844 | 3 | 3,037 |
| `28047002600` | 0 | Missing | 0.425 | 1 | 3,644 |
| `36103135003` | 1 | Missing | 0.343 | 1 | 215 |



### The measured-share file

`tract_level_ucmr_measured_share{_v2,_tr2000}.csv` (SAS: `tract_ucmr_measured_v2`,
`tract_ucmr_measured_tr2000`) has one row per tract, every tract, and is the same
for both cutoffs. For each contaminant column:

| Column | Meaning |
|---|---|
| `{contaminant}_share` | People on systems with a value / `tract_total_pop`. The cutoff is applied to this, unrounded. |
| `{contaminant}_people` | Estimated people on systems with a value |
| `{contaminant}_systems` | Number of systems with a value |

Its column names use `pws` (`dcpa_medpws_share`) where the final file uses `cws`
(`dcpa_medcws_weighted`). Arsenic and TTHM have their own:
`epa_6yr_review/tract_level_syr6_measured_share{_v2,_tr2000}.csv`.

## Filters Applied (Script 05)

1. **At least one UCMR estimate** — Tracts are kept if at least one weighted UCMR
   column survives the cutoff (`n_ucmr_estimates > 0`). This drops every tract
   the old `pws_coverage_proportion >= 0.5` filter did, plus a few that passed it
   but have no single contaminant over the cutoff.

   | Build | Weighted tract file | Final, 50% cutoff | Final, 70% cutoff | Before December 2026 |
   |---|---|---|---|---|
   | 2010 v2 | 67,278 | 53,841 | 49,057 | 53,862 |
   | 2000 | 60,200 | 48,096 | 43,934 | 48,126 |

   The final counts are after the special-use and water tract removal below.
2. **Special-use tract removal** — Tracts with FIPS suffix codes indicating
   special land use (980000–989999) are dropped from the contaminant data.
3. **Covariate-side tract removal** — Water tracts (990000–999800) and
   special land use tracts are also removed from the covariate table before
   the final join.

## Covariate Sources

### 2010 tracts (`ucmr_tract_exposure_covariates_v2_cut50` / `_cut70`)

| Covariate | Geography | Source | Time Period | Prep Script |
|-----------|-----------|--------|-------------|-------------|
| Race/ethnicity (% NH-White, NH-Black, NH-Asian, Hispanic, NH-Multiple, NH-Other) | Tract | ACS 5-year (2006–2010, midpoint 2008) via `{tidycensus}` | 2010 | `code/covariates_prep/get_acs_measures.R` |
| Poverty rate (all ages) | Tract | ACS 5-year | 2010 | same |
| Median household income | Tract | ACS 5-year | 2010 | same |
| % high school graduate or higher (25+) | Tract | ACS 5-year | 2010 | same |
| Population density (per sq km) | Tract | ACS 5-year population / `{tigris}` ALAND10 | 2010 | same |
| Tree canopy cover (%) | Tract | MRLC/NLCD Tree Canopy dataset | 2008 | `code/covariates_prep/mlrc_land_cover/01_combine_2008_tree_canopy.R` |
| NDVI (mean, median, max) | Tract | Landsat 5/7 via Michelle's Google Earth Engine code, water-masked | 2008 | `code/covariates_prep/automate_ndvi_modis_pulls.R` + GEE companion |
| PM2.5 annual mean (µg/m³) | Tract | EPA RSIG Downscaler model | 2008 | `code/covariates_prep/get_2008_pm25_data.R` |
| Arsenic & TTHM median exposure (from 6-year review) | Tract | EPA Six-Year Review compliance monitoring (SYR 2–4), population-weighted to tract | 2006–2011 | `code/epa_6yr_treview/` scripts |
| Smoking prevalence (%) | County | Dwyer-Lindgren et al. modeled estimates | 2008 | `code/covariates_prep/clean_smoking_prevalence_estimates.R` |

### 2000 tracts (`ucmr_tract_exposure_covariates_tr2000_cut50` / `_cut70`)

| Covariate | Geography | Source | Time Period | Prep Script |
|-----------|-----------|--------|-------------|-------------|
| Race/ethnicity (% NH-White, NH-Black, NH-Asian, Hispanic, NH-Multiple, NH-Other) | Tract | ACS 5-year (2005–2009), the last release on 2000 tract boundaries, via `{tidycensus}` | 2009 | `code/covariates_prep/get_acs_measures.R` (`year = 2009`) |
| Poverty rate (all ages) | Tract | ACS 5-year | 2009 | same |
| Median household income | Tract | ACS 5-year (2009 dollars) | 2009 | same |
| % high school graduate or higher (25+) | Tract | ACS 5-year | 2009 | same |
| Population density (per sq km) | Tract | ACS 5-year population / `{tigris}` ALAND00 | 2009 | same |
| Tree canopy cover (%) | Tract | MRLC/NLCD Tree Canopy dataset, zonal means on 2000 tracts (CONUS from the HEAT study's 2000-tract zonal stats; AK/HI from the same USFS rasters as 2010) | 2008 | `code/covariates_prep/mlrc_land_cover/01_combine_2008_tree_canopy.R` |
| NDVI (mean, median, max) | Tract | Landsat 5/7 via Google Earth Engine, water-masked, computed on 2000 tracts with the same settings as 2010 | 2008 | `code/covariates_prep/ndvi/export_tracts_for_gee.R` + `gee_tract00_ndvi_2008_watermask.js` |
| PM2.5 annual mean (µg/m³) | Tract | EPA RSIG Downscaler model, moved from 2010 tracts with the HEAT study's population-weighted crosswalk (the downscaler only exists on 2010 tracts); `pm25_w_coverage` gives the share covered | 2008 | `code/covariates_prep/crosswalk_pm25_tract00.R` |
| Arsenic & TTHM median exposure (from 6-year review) | Tract | EPA Six-Year Review compliance monitoring (SYR 2–4), population-weighted to 2000 tracts | 2006–2011 | `code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R` |
| Smoking prevalence (%) | County | Dwyer-Lindgren et al. modeled estimates, re-keyed to 2000 county FIPS | 2008 | `code/covariates_prep/clean_smoking_prevalence_estimates.R` |



## Key Variables in the Final Dataset

The final dataset (`ucmr_exposure_fin`) is passed through `janitor::clean_names()`
so all column names are snake_case. It contains:

- **Tract identifier**: `tract_geoid` (11-digit 2010 Census FIPS)
- **~90 weighted contaminant columns** named `{chemical}_{stat}_weighted` where
  stat is `medcws` (median across system samples) or `maxcws` (maximum). Missing
  where the tract is under the coverage cutoff for that contaminant
- **~45 detection flag columns** named `{chemical}_detectcws` (binary)
- **Population/coverage fields**: `tract_total_pop`, `n_cws_ucmr`, `ct_pop_cws`,
  `cws_coverage_proportion`, `prop_no_cws`, `n_ucmr_estimates` (number of
  weighted UCMR columns not missing). 03's files use `pws` in these names; 05
  renames them to `cws`
- **ACS demographics**: `race_whitenh`, `race_blacknh`, `pov_allage`, `medhhinc`, etc.
- **Environmental measures**: `tree_can`, `ndvi_mean`, `ndvi_median`, `ndvi_max`,
  `mean_pm25_value`, `mean_pm25_sd`
- **6-year review**: `arsenic_fin_median_weighted`, `tthm_fin_median_weighted`,
  plus detect flags and coverage fields
- **Smoking**: `smoking_prev`, `smoking_prev_lower`, `smoking_prev_upper` (county-level)

## Census Geography

All spatial operations use 2010 Census tract and block group boundaries. Water
system boundaries come from EPA's Safe Drinking Water Information System (SDWIS)
v3 service area polygons. Projections used: EPSG:5070 (contiguous US),
EPSG:3338 (Alaska), EPSG:3759 (Hawaii).
