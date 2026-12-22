#' PURPOSE:
#'   Sanity checks for the 2000 tract vintage build, comparing against the
#'   2010 build where it makes sense. Run section by section after each stage:
#'
#'     Section 1-2  after 00_convert_to_geoparquet.R
#'     Section 3    after 02_intersect_census_pws.R
#'     Section 4-5  after 03_add_population_weights.R
#'     Section 6    after code/covariates_prep/get_acs_measures.R
#'     Section 7    after code/covariates_prep/clean_smoking_prevalence_estimates.R
#'     Section 8    after code/covariates_prep/crosswalk_pm25_tract00.R
#'     Section 9    after code/covariates_prep/mlrc_land_cover/01_combine_2008_tree_canopy.R
#'     Section 10   after code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R
#'     Section 11   after the GEE NDVI export (code/covariates_prep/ndvi/)
#'     Section 12   after 05_combine_covars.R
#'
#'   Hard failures use stopifnot(). Comparisons just print, for eyeballing.
#' ==========================================================================

library(tidyverse)
library(duckdb)

Sys.setenv(CENSUS_VINTAGE = "2000")
source(here::here('code', 'weight_contam_flow', '_config.R'))

census_dir <- here::here('data', 'source_data', 'census_boundaries')

#' Later sections need later pipeline stages. If you source the whole file early,
#' stop with a plain message at the first section whose inputs don't exist yet.
stop_if_not_ready <- function(path, needs) {
  if (!file.exists(path)) {
    stop(
      "Checks stop here (expected at this stage): ",
      basename(path),
      " doesn't exist yet. Run ",
      needs,
      " first.",
      call. = FALSE
    )
  }
}

#' 2010 comparison files: the fixed v2 file once it exists (same bugs fixed as
#' 2000: #7, #8, Weld County), otherwise the delivered v1 file. Says which.
path_2010 <- function(v1) {
  v2 <- str_replace(v1, "(\\.[a-z]+)$", "_v2\\1")
  use <- if (file.exists(here::here(v2))) v2 else v1
  cli::cli_alert_info("2010 comparison: {basename(use)}")
  here::here(use)
}

#' Geoparquet metadata trips up duckdb's read_parquet, so use arrow and skip geometry
read_pop <- function(path) {
  arrow::read_parquet(path, col_select = c("GEOID", "value")) |>
    as_tibble()
}

tract00 <- read_pop(file.path(census_dir, 'tracts', 'tract00_national.parquet'))
bg00 <- read_pop(file.path(census_dir, 'block_groups', 'bg00_national.parquet'))
tract10 <- read_pop(file.path(census_dir, 'tracts', 'tract10_national.parquet'))


## =======================================================================
# 1. Population totals ----
## =======================================================================
#' 2000 Census resident population, 50 states + DC: 281,421,906

us_pop_2000 <- 281421906

cli::cli_h1('1. Population totals')
cli::cli_alert('tract00 total: {format(sum(tract00$value), big.mark = ",")}')
cli::cli_alert('bg00 total:    {format(sum(bg00$value), big.mark = ",")}')
cli::cli_alert('n tracts 2000: {nrow(tract00)} | n tracts 2010: {nrow(tract10)}')
cli::cli_alert('n block groups 2000: {nrow(bg00)}')

stopifnot(sum(tract00$value) == us_pop_2000)
stopifnot(sum(bg00$value) == us_pop_2000)

#' Every tract's population should equal the sum of its block groups
tract_vs_bg <-
  bg00 |>
  mutate(GEOID = substr(GEOID, 1, 11)) |>
  summarise(bg_pop = sum(value), .by = GEOID) |>
  full_join(tract00 |> rename(tract_pop = value), by = 'GEOID') |>
  mutate(diff = coalesce(tract_pop, 0) - coalesce(bg_pop, 0))

tract_vs_bg |> filter(diff != 0) |> print()
stopifnot(all(tract_vs_bg$diff == 0))


## =======================================================================
# 2. ID formats & tract code ranges ----
## =======================================================================

cli::cli_h1('2. IDs')

stopifnot(all(nchar(tract00$GEOID) == 11))
stopifnot(all(nchar(bg00$GEOID) == 12))
stopifnot(!anyDuplicated(tract00$GEOID))
stopifnot(!anyDuplicated(bg00$GEOID))

#' Every block group rolls up to a tract we have, and vice versa
stopifnot(all(substr(bg00$GEOID, 1, 11) %in% tract00$GEOID))
stopifnot(all(tract00$GEOID %in% substr(bg00$GEOID, 1, 11)))

#' The 05 script's filters assume 2010 tract numbering (98xxxx special use,
#' 99xxxx water). Tabulate 2000 codes so we can set the right filters later.
tract00 |>
  mutate(
    tract_code = substr(GEOID, 6, 11),
    code_range = case_when(
      tract_code == '000000' ~ '000000',
      str_starts(tract_code, '99') ~ '99xxxx',
      str_starts(tract_code, '98') ~ '98xxxx',
      str_starts(tract_code, '94') ~ '94xxxx',
      TRUE ~ 'other'
    )
  ) |>
  summarise(
    n_tracts = n(),
    n_zero_pop = sum(value == 0),
    pop = sum(value),
    .by = code_range
  ) |>
  print()


## =======================================================================
# 3. Intersections & block group weights ----
## =======================================================================

cli::cli_h1('3. Intersections')

stop_if_not_ready(db_path, "01_ingest_*, 01d_copy_water_tables.R and 02_intersect_census_pws.R")

con00 <- dbConnect(duckdb(), db_path, read_only = TRUE)
con10 <- dbConnect(duckdb(), path_2010(db_path_2010_v1), read_only = TRUE)

ucmr_pwsids <-
  haven::read_sas(file.path(shared_dir, 'ucmrcombined_pwscoded.sas7bdat')) |>
  distinct(PWSID) |>
  pull()

#' How many UCMR systems intersect at least one tract, by vintage? Should be
#' near-identical: the water boundaries are the same, only the census changed.
n_ucmr_pws <- function(con, tbl_name) {
  tbl(con, tbl_name) |>
    distinct(PWSID) |>
    collect() |>
    filter(PWSID %in% ucmr_pwsids) |>
    nrow()
}

cli::cli_alert(
  'UCMR PWSIDs intersecting tracts | 2000: {n_ucmr_pws(con00, "weighting.us_tract00_pws_v3")} | 2010: {n_ucmr_pws(con10, "weighting.us_tract10_pws_v3")}'
)

#' After normalisation in 03, a block group's weights should never sum past 1.
#' Recompute the pre-normalisation weights (share of each block group's area
#' inside each UCMR system) for BOTH vintages, so 2000 can be judged against
#' how the original 2010 build behaved.
#' Drops exact duplicate rows first, matching bg_pws_dedup in 03 (six PWSIDs have
#' identical repeated rows in the water tables; summing them inflated weights up to ~6.5)
bg_pws_weights <- function(con, tbl_name, area_col) {
  tbl(con, tbl_name) |>
    filter(PWSID %in% ucmr_pwsids) |>
    distinct(GEOID, PWSID, PWS_Name, overlap_area, !!sym(area_col)) |>
    summarise(
      overlap_area = sum(overlap_area, na.rm = TRUE),
      bg_area = first(!!sym(area_col)),
      .by = c(GEOID, PWSID, PWS_Name)
    ) |>
    mutate(wgt = overlap_area / bg_area) |>
    collect()
}

bg_pairs <- list(
  `2000` = bg_pws_weights(
    con00,
    'weighting.us_bg00_group_pws_v3',
    'block00_group_5070_area'
  ),
  `2010` = bg_pws_weights(
    con10,
    'weighting.us_bg10_group_pws_v3',
    'block10_group_5070_area'
  )
)

#' One row per block group: total weight and number of UCMR systems touching it
bg_wgt_sums <-
  map(bg_pairs, \(dat) {
    dat |>
      summarise(wgt_sum = sum(wgt), n_pws = n(), .by = GEOID)
  })

#' A block group served by a single system can't be more than fully covered by it
single_system_over_1 <-
  bg_wgt_sums |>
  map_int(\(dat) sum(dat$n_pws == 1 & dat$wgt_sum > 1 + 1e-6))

print(single_system_over_1)
stopifnot(all(single_system_over_1 == 0))

#' 3a. Side-by-side summary. Similar shares over 1 and similar tails = 2000
#' build is behaving like the original
bg_wgt_sums |>
  imap(\(dat, vintage) {
    dat |>
      summarise(
        vintage = vintage,
        n_bg = n(),
        n_over_1 = sum(wgt_sum > 1 + 1e-9),
        pct_over_1 = round(mean(wgt_sum > 1 + 1e-9), 3),
        median_wgt_sum = round(median(wgt_sum), 3),
        p99_wgt_sum = round(quantile(wgt_sum, .99), 2),
        max_wgt_sum = round(max(wgt_sum), 2)
      )
  }) |>
  list_rbind() |>
  print()

#' 3b. The five most-overlapped block groups in each vintage
bg_wgt_sums |>
  imap(\(dat, vintage) {
    dat |>
      slice_max(wgt_sum, n = 5) |>
      mutate(vintage = vintage, .before = 1)
  }) |>
  list_rbind() |>
  print()

#' 3c. Which systems stack up in the single worst 2000 block group?
worst_bg_00 <- bg_wgt_sums$`2000` |> slice_max(wgt_sum, n = 1) |> pull(GEOID)

cli::cli_alert('Systems overlapping 2000 block group {worst_bg_00}:')

bg_pairs$`2000` |>
  filter(GEOID == worst_bg_00) |>
  arrange(desc(wgt)) |>
  select(PWSID, PWS_Name, wgt) |>
  print(n = Inf)

dbDisconnect(con00)
dbDisconnect(con10)


## =======================================================================
# 4. 2000 vs 2010 results ----
## =======================================================================

cli::cli_h1('4. 2000 vs 2010 results')

#' The 2000 tract files depend on the coverage cutoff (tract_sfx): 50 by default,
#' or set COVERAGE_CUTOFF = "70" first. The 2010 file here is v1, which counts
#' unmeasured systems as 0, so expect the 2000 contaminant means to be higher.

results_dir <- here::here('data', 'results')

stop_if_not_ready(
  file.path(results_dir, str_glue('weighted_tract_level_ucmr_contam_wide{tract_sfx}.csv')),
  "03_add_population_weights.R"
)

tract_res <- list(
  `2000` = read_csv(
    file.path(results_dir, str_glue('weighted_tract_level_ucmr_contam_wide{tract_sfx}.csv')),
    col_types = cols(tract_geoid = col_character())
  ),
  `2010` = read_csv(
    path_2010('data/results/weighted_tract_level_ucmr_contam_wide.csv'),
    col_types = cols(tract_geoid = col_character())
  )
)

pws_res <- list(
  `2000` = read_csv(
    file.path(results_dir, 'weighted_pws_level_ucmr_contam_wide_tr2000.csv')
  ),
  `2010` = read_csv(
    path_2010('data/results/weighted_pws_level_ucmr_contam_wide.csv')
  )
)

#' 4a. Estimated population served per water system should track closely
pws_served <-
  pws_res$`2000` |>
  select(PWSID, served_pop_00 = served_pop) |>
  inner_join(
    pws_res$`2010` |> select(PWSID, served_pop_10 = served_pop, Population_Served_Count),
    by = 'PWSID'
  )

cli::cli_alert(
  'Corr of served pop per PWS, 2000 vs 2010: {round(cor(pws_served$served_pop_00, pws_served$served_pop_10, use = "complete.obs"), 3)}'
)
cli::cli_alert(
  'PWS in 2000 only: {length(setdiff(pws_res$`2000`$PWSID, pws_res$`2010`$PWSID))} | 2010 only: {length(setdiff(pws_res$`2010`$PWSID, pws_res$`2000`$PWSID))}'
)

#' 4b. Coverage distribution & share of tracts with >= 50% coverage by any UCMR
#' system (the v1 filter; 05 now keeps tracts with n_ucmr_estimates > 0)
tract_res |>
  imap(\(dat, vintage) {
    dat |>
      summarise(
        vintage = vintage,
        n_tracts = n(),
        cov_p25 = quantile(pws_coverage_proportion, .25, na.rm = TRUE),
        cov_median = median(pws_coverage_proportion, na.rm = TRUE),
        cov_p75 = quantile(pws_coverage_proportion, .75, na.rm = TRUE),
        n_kept_50 = sum(pws_coverage_proportion >= .5, na.rm = TRUE),
        pct_kept_50 = mean(pws_coverage_proportion >= .5, na.rm = TRUE)
      )
  }) |>
  list_rbind() |>
  print()

#' 4c. National served-population-weighted mean of each contaminant's median.
#' Should be close across vintages; big gaps point at a weighting problem.
national_means <-
  tract_res |>
  imap(\(dat, vintage) {
    dat |>
      summarise(across(
        ends_with('_medpws_weighted'),
        \(x) weighted.mean(x, w = ct_pop_pws, na.rm = TRUE)
      )) |>
      pivot_longer(everything(), names_to = 'measure', values_to = vintage)
  }) |>
  reduce(full_join, by = 'measure') |>
  mutate(pct_diff = (`2000` - `2010`) / `2010`) |>
  arrange(desc(abs(pct_diff)))

print(national_means, n = Inf)


## =======================================================================
# 5. Spot check | Delaware ----
## =======================================================================
#' Small state you've already walked through in quarto/de_walkthrough_v2

cli::cli_h1('5. Delaware spot check')

tract_res |>
  imap(\(dat, vintage) {
    dat |>
      filter(str_starts(tract_geoid, '10')) |>
      summarise(
        vintage = vintage,
        n_tracts = n(),
        tract_pop = sum(tract_total_pop, na.rm = TRUE),
        pop_served = sum(ct_pop_pws, na.rm = TRUE),
        median_coverage = median(pws_coverage_proportion, na.rm = TRUE),
        mean_n_pws = mean(n_pws_ucmr, na.rm = TRUE)
      )
  }) |>
  list_rbind() |>
  print()


## =======================================================================
# 6. Covariates | ACS 2005-2009 ----
## =======================================================================
#' After code/covariates_prep/get_acs_measures.R (vintage 2000).
#' The 2005-2009 ACS is published on 2000 tracts, so IDs should match the
#' build's tracts almost exactly.

cli::cli_h1('6. ACS 2005-2009 covariates')

acs_file <- here::here(covariate_dir, 'acs5_2009', 'acs_2009_covariates_tr2000.csv')
stop_if_not_ready(acs_file, "code/covariates_prep/get_acs_measures.R")

acs00 <- read_csv(acs_file, col_types = cols(GEOID = col_character()))

stopifnot(all(nchar(acs00$GEOID) == 11))
stopifnot(!anyDuplicated(acs00$GEOID))

cli::cli_alert(
  'ACS tracts: {nrow(acs00)} | build tracts: {nrow(tract00)} | ACS not in build: {sum(!acs00$GEOID %in% tract00$GEOID)} | build not in ACS: {sum(!tract00$GEOID %in% acs00$GEOID)}'
)

#' Build tracts missing from the ACS: are they the zero-population ones?
tract00 |>
  filter(!GEOID %in% acs00$GEOID) |>
  summarise(n = n(), n_zero_pop = sum(value == 0), pop = sum(value)) |>
  print()

#' ACS total population is a 2005-2009 average, so expect ~300M (vs 281M in 2000)
cli::cli_alert(
  'ACS total population: {format(sum(acs00$race_totalE, na.rm = TRUE), big.mark = ",")}'
)

#' Missing values by measure (small tracts have suppressed / NA estimates)
acs00 |>
  summarise(across(
    c(RACE_WHITENH, POV_ALLAGE, MEDHHINC, PCT_HSPLUS, POP_DENSITY_SQKM),
    \(x) sum(is.na(x) | is.infinite(x))
  )) |>
  print()

#' Population-weighted means should be close to the 2010 file's
acs10 <- read_csv(
  here::here('data', 'covariates', 'acs5_2010', 'acs_2010_covariates.csv'),
  col_types = cols(GEOID = col_character())
)

list(`2005-09` = acs00, `2006-10` = acs10) |>
  imap(\(dat, rel) {
    dat |>
      summarise(
        release = rel,
        n_tracts = n(),
        across(
          c(RACE_WHITENH, RACE_BLACKNH, RACE_HISP, POV_ALLAGE, PCT_HSPLUS),
          \(x) weighted.mean(x, w = race_totalE, na.rm = TRUE)
        ),
        median_hhinc = median(MEDHHINC, na.rm = TRUE)
      )
  }) |>
  list_rbind() |>
  print(width = Inf)


## =======================================================================
# 7. Covariates | County smoking prevalence ----
## =======================================================================
#' After code/covariates_prep/clean_smoking_prevalence_estimates.R (vintage 2000).
#' Every build tract's county should have an estimate.

cli::cli_h1('7. Smoking prevalence (county)')

smoking_file <- here::here(
  covariate_dir,
  'smoking_prevalence',
  'clean_county_smoking_estimates_tr2000.csv'
)
stop_if_not_ready(smoking_file, "code/covariates_prep/clean_smoking_prevalence_estimates.R")

smoking00 <- read_csv(smoking_file, col_types = cols(GEOID00 = col_character()))

stopifnot(!anyDuplicated(smoking00$GEOID00))
stopifnot(!anyNA(smoking00$smoking_prev))

n_tracts_no_smoking <- sum(!substr(tract00$GEOID, 1, 5) %in% smoking00$GEOID00)
cli::cli_alert(
  'Counties: {nrow(smoking00)} | build tracts with no county estimate: {n_tracts_no_smoking}'
)
stopifnot(n_tracts_no_smoking == 0)

#' The four 2000-only counties, filled from their 2010 successors
smoking00 |>
  filter(GEOID00 %in% c('51560', '02201', '02232', '02280')) |>
  print()


## =======================================================================
# 8. Covariates | PM2.5 (2008 annual, crosswalked) ----
## =======================================================================
#' After code/covariates_prep/crosswalk_pm25_tract00.R. The downscaler covers
#' the contiguous US only, so AK / HI have no PM2.5 (as in 2010).

cli::cli_h1('8. PM2.5 (2008 annual, crosswalked from 2010 tracts)')

pm25_file <- here::here(covariate_dir, 'pm25_downscaler', 'pm25_2008_tract00.csv')
stop_if_not_ready(pm25_file, "code/covariates_prep/crosswalk_pm25_tract00.R")

pm25_00 <- read_csv(pm25_file, col_types = cols(GEOID00 = col_character()))
pm25_10 <- read_csv(
  here::here('data', 'covariates', 'pm25_downscaler', 'pm25_2008_tract10.csv'),
  col_types = cols(GEOID10 = col_character())
)

stopifnot(!anyDuplicated(pm25_00$GEOID00))

conus00 <- tract00 |> filter(!substr(GEOID, 1, 2) %in% c('02', '15'))
cli::cli_alert(
  'CONUS build tracts: {nrow(conus00)} | with PM2.5: {sum(conus00$GEOID %in% pm25_00$GEOID00[!is.na(pm25_00$mean_pm25_value)])} | partial coverage (< 1): {sum(pm25_00$pm25_w_coverage < 0.999)}'
)

#' Tracts that didn't change (same ID in both) should keep the 2010 value
unchanged <-
  pm25_00 |>
  inner_join(pm25_10, by = c('GEOID00' = 'GEOID10'), suffix = c('_00', '_10')) |>
  filter(pm25_w_coverage > 0.9999)
cli::cli_alert(
  'Same-ID tracts: {nrow(unchanged)} | median abs diff vs 2010: {signif(median(abs(unchanged$mean_pm25_value_00 - unchanged$mean_pm25_value_10)), 3)}'
)

#' Population-weighted national mean should be close across vintages
cli::cli_alert(
  'Pop-weighted mean PM2.5 | 2000 tracts: {round(weighted.mean(pm25_00$mean_pm25_value, conus00$value[match(pm25_00$GEOID00, conus00$GEOID)], na.rm = TRUE), 3)} | 2010 tracts: {round(weighted.mean(pm25_10$mean_pm25_value, tract10$value[match(pm25_10$GEOID10, tract10$GEOID)], na.rm = TRUE), 3)}'
)


## =======================================================================
# 9. Covariates | Tree canopy (2008) ----
## =======================================================================
#' After code/covariates_prep/mlrc_land_cover/01_combine_2008_tree_canopy.R.
#' CONUS from HEAT's tract00 zonal stats; AK / HI from zonal stats on 2000
#' tracts. The AK raster only covers Southeast Alaska, so most AK tracts are
#' NA (same as 2010).

cli::cli_h1('9. Tree canopy (2008)')

tc_file <- here::here(covariate_dir, 'mlrc_land_cover', 'tract00_tree_canopy_08.csv')
stop_if_not_ready(tc_file, "code/covariates_prep/mlrc_land_cover/01_combine_2008_tree_canopy.R")

tc00 <- read_csv(tc_file, col_types = cols(GEOID00 = col_character()))
tc10 <- read_csv(
  here::here('data', 'covariates', 'mlrc_land_cover', 'tract10_tree_canopy_08.csv'),
  col_types = cols(GEOID10 = col_character())
)

stopifnot(!anyDuplicated(tc00$GEOID00))
stopifnot(all(tc00$year == 2008))

#' Build tracts with no row / no value, by region, with population
tract00 |>
  mutate(
    region = if_else(substr(GEOID, 1, 2) %in% c('02', '15'), substr(GEOID, 1, 2), 'CONUS'),
    in_file = GEOID %in% tc00$GEOID00,
    has_value = GEOID %in% tc00$GEOID00[!is.na(tc00$tree_can)]
  ) |>
  summarise(
    n = n(),
    no_row = sum(!in_file),
    no_row_pop = sum(value[!in_file]),
    no_value = sum(!has_value),
    .by = region
  ) |>
  print()

#' Population-weighted mean canopy, CONUS, vs 2010
cli::cli_alert(
  'Pop-weighted mean tree canopy (CONUS) | 2000 tracts: {round(weighted.mean(tc00$tree_can, tract00$value[match(tc00$GEOID00, tract00$GEOID)], na.rm = TRUE), 2)} | 2010 tracts: {round(weighted.mean(tc10$tree_can, tract10$value[match(tc10$GEOID10, tract10$GEOID)], na.rm = TRUE), 2)}'
)

#' Same-ID tracts should be close (both are zonal means on near-identical shapes)
same_id <- inner_join(tc00, tc10, by = c('GEOID00' = 'GEOID10'), suffix = c('_00', '_10'))
cli::cli_alert(
  'Same-ID tracts: {nrow(same_id)} | correlation: {round(cor(same_id$tree_can_00, same_id$tree_can_10, use = "complete.obs"), 3)} | median abs diff: {round(median(abs(same_id$tree_can_00 - same_id$tree_can_10), na.rm = TRUE), 3)}'
)


## =======================================================================
# 10. Covariates | Arsenic & TTHM (Six-Year Review) ----
## =======================================================================
#' After code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R (vintage
#' 2000). Uses the same UCMR-system weights as 03, so it should have the same
#' tracts and served population as the 2000 UCMR results.

cli::cli_h1('10. Arsenic & TTHM (Six-Year Review)')

syr_file <- here::here(
  covariate_dir,
  'epa_6yr_review',
  str_glue('weighted_tract_level_syr6_contam_wide{tract_sfx}.csv')
)
stop_if_not_ready(syr_file, "code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R")

syr00 <- read_csv(syr_file, col_types = cols(tract_geoid = col_character()))
syr10 <- read_csv(
  path_2010('data/covariates/epa_6yr_review/weighted_tract_level_syr6_contam_wide.csv'),
  col_types = cols(tract_geoid = col_character())
)

stopifnot(!anyDuplicated(syr00$tract_geoid))
stopifnot(setequal(syr00$tract_geoid, tract_res$`2000`$tract_geoid))
stopifnot(isTRUE(all.equal(
  syr00$ct_pop_pws_syr[match(tract_res$`2000`$tract_geoid, syr00$tract_geoid)],
  tract_res$`2000`$ct_pop_pws
)))
cli::cli_alert_success('Same tracts and served population as the 2000 UCMR results')

#' Served-population-weighted means, missing values and detection shares.
#' (The 2010 v1 file still has the #7 duplicate bug in 76 tracts; v2 doesn't.)
list(`2000` = syr00, `2010` = syr10) |>
  imap(\(dat, vintage) {
    dat |>
      summarise(
        vintage = vintage,
        n_tracts = n(),
        arsenic_wmean = weighted.mean(arsenic_fin_median_weighted, ct_pop_pws_syr, na.rm = TRUE),
        tthm_wmean = weighted.mean(tthm_fin_median_weighted, ct_pop_pws_syr, na.rm = TRUE),
        arsenic_na = mean(is.na(arsenic_fin_median_weighted)),
        tthm_na = mean(is.na(tthm_fin_median_weighted)),
        arsenic_detect = mean(arsenic_detect_flag, na.rm = TRUE),
        tthm_detect = mean(tthm_detect_flag, na.rm = TRUE)
      )
  }) |>
  list_rbind() |>
  print(width = Inf)


## =======================================================================
# 11. Covariates | NDVI (2008, Landsat 5 + 7, water-masked) ----
## =======================================================================
#' After the GEE run (code/covariates_prep/ndvi/gee_tract00_ndvi_2008_watermask.js)
#' and saving its CSV to covariate_dir/ndvi/. Native to 2000 tracts. 05 rebuilds
#' the tract ID from GISJOIN; here GEOID from GEE must agree with it.

cli::cli_h1('11. NDVI (2008)')

ndvi_file <- here::here(
  covariate_dir,
  'ndvi',
  'tract2000_L5L7C2L2_NDVI_mean_median_max_2008_watermask.csv'
)
stop_if_not_ready(ndvi_file, "the GEE NDVI export (save its CSV to covariate_dir/ndvi/)")

ndvi00 <- read_csv(ndvi_file, col_types = cols(GEOID = col_character(), GISJOIN = col_character()))
ndvi10 <- read_csv(
  here::here(
    'data', 'covariates', 'nvdi',
    'tract2010_L5L7C2L2_NDVI_mean_median_max_2008_watermask (1).csv'
  ),
  col_types = cols(GISJOIN = col_character())
) |>
  mutate(GEOID = str_c(str_sub(GISJOIN, 2, 3), str_sub(GISJOIN, 5, 7), str_sub(GISJOIN, 9, 14)))

stopifnot(!anyDuplicated(ndvi00$GEOID))
stopifnot(all(ndvi00$year == 2008))
stopifnot(identical(
  ndvi00$GEOID,
  str_c(str_sub(ndvi00$GISJOIN, 2, 3), str_sub(ndvi00$GISJOIN, 5, 7), str_sub(ndvi00$GISJOIN, 9, 14))
))
stopifnot(all(ndvi00$GEOID %in% tract00$GEOID))

#' Build tracts with no row / no value, by region, with population
#' (the 121 empty-geometry tracts weren't uploaded to GEE)
tract00 |>
  mutate(
    region = if_else(substr(GEOID, 1, 2) %in% c('02', '15'), substr(GEOID, 1, 2), 'CONUS'),
    in_file = GEOID %in% ndvi00$GEOID,
    has_value = GEOID %in% ndvi00$GEOID[!is.na(ndvi00$ndvi_mean)]
  ) |>
  summarise(
    n = n(),
    no_row = sum(!in_file),
    no_row_pop = sum(value[!in_file]),
    no_value = sum(!has_value),
    no_value_pop = sum(value[!has_value]),
    .by = region
  ) |>
  print()

#' Population-weighted means vs 2010
list(`2000` = list(ndvi00, tract00), `2010` = list(ndvi10, tract10)) |>
  imap(\(x, vintage) {
    pop <- x[[2]]$value[match(x[[1]]$GEOID, x[[2]]$GEOID)]
    x[[1]] |>
      summarise(
        vintage = vintage,
        n_tracts = n(),
        ndvi_mean_wmean = weighted.mean(ndvi_mean, pop, na.rm = TRUE),
        ndvi_median_wmean = weighted.mean(ndvi_median, pop, na.rm = TRUE),
        ndvi_max_wmean = weighted.mean(ndvi_max, pop, na.rm = TRUE),
        nobs_median = median(nobs_mean, na.rm = TRUE),
        ndvi_na = mean(is.na(ndvi_mean))
      )
  }) |>
  list_rbind() |>
  print(width = Inf)

#' Same-ID tracts should be close (same imagery, near-identical shapes)
same_id <- inner_join(ndvi00, ndvi10, by = 'GEOID', suffix = c('_00', '_10'))
cli::cli_alert(
  'Same-ID tracts: {nrow(same_id)} | ndvi_mean correlation: {round(cor(same_id$ndvi_mean_00, same_id$ndvi_mean_10, use = "complete.obs"), 3)} | median abs diff: {signif(median(abs(same_id$ndvi_mean_00 - same_id$ndvi_mean_10), na.rm = TRUE), 3)}'
)


## =======================================================================
# 12. Combined file (05_combine_covars.R) ----
## =======================================================================
#' After 05_combine_covars.R with CENSUS_VINTAGE = 2000. Compares against the
#' delivered 2010 file: same columns apart from vintage-specific names, same
#' kind of missingness per covariate.

cli::cli_h1('12. Combined file (05)')

fin_file <- here::here('data', 'results', str_glue('ucmr_tract_exposure_covariates{tract_sfx}.csv'))
stop_if_not_ready(fin_file, "code/weight_contam_flow/05_combine_covars.R")

fin00 <- read_csv(fin_file, col_types = cols(tract_geoid = col_character(), co_geoid = col_character()))
fin10 <- read_csv(
  path_2010('data/results/ucmr_tract_exposure_covariates.csv'),
  col_types = cols(tract_geoid = col_character(), co_geoid = col_character())
)
#' The delivered 2010 (v1) file has doubled UCMR 5 suffixes (fts62_5_5 etc.)
#' from an interactive re-run; 05 now gives fts62_5. No-op for v2.
names(fin10) <- str_replace(names(fin10), '_5_5', '_5')

stopifnot(!anyDuplicated(fin00$tract_geoid))
stopifnot(all(nchar(fin00$tract_geoid) == 11))
stopifnot(all(fin00$tract_geoid %in% tract00$GEOID))
stopifnot(all(fin00$n_ucmr_estimates > 0))
stopifnot(all(fin00$co_geoid == substr(fin00$tract_geoid, 1, 5)))

cli::cli_alert('Tracts | 2000: {nrow(fin00)} ({format(sum(fin00$tract_total_pop), big.mark = ",")} people) | 2010: {nrow(fin10)} ({format(sum(fin10$tract_total_pop), big.mark = ",")} people)')
cli::cli_alert('Only in 2000: {toString(setdiff(names(fin00), names(fin10)))}')
cli::cli_alert('Only in 2010: {toString(setdiff(names(fin10), names(fin00)))}')

#' Missing share per covariate, both vintages (contaminant columns skipped)
covar_cols <- c(
  'medhhinc', 'pov_allage', 'pct_hsplus', 'pop_density_sqkm',
  'arsenic_fin_median_weighted', 'tthm_fin_median_weighted',
  'tree_can', 'ndvi_mean', 'mean_pm25_value', 'smoking_prev'
)
list(`2000` = fin00, `2010` = fin10) |>
  imap(\(dat, vintage) {
    dat |>
      summarise(across(all_of(covar_cols), \(x) mean(is.na(x)))) |>
      mutate(vintage = vintage, .before = 1)
  }) |>
  list_rbind() |>
  pivot_longer(-vintage, names_to = 'covariate', values_to = 'share_missing') |>
  pivot_wider(names_from = vintage, values_from = share_missing) |>
  print(n = Inf)

#' Population-weighted covariate means, both vintages
list(`2000` = fin00, `2010` = fin10) |>
  imap(\(dat, vintage) {
    dat |>
      summarise(across(all_of(covar_cols), \(x) weighted.mean(x, tract_total_pop, na.rm = TRUE))) |>
      mutate(vintage = vintage, .before = 1)
  }) |>
  list_rbind() |>
  pivot_longer(-vintage, names_to = 'covariate', values_to = 'pop_wmean') |>
  pivot_wider(names_from = vintage, values_from = pop_wmean) |>
  print(n = Inf)
