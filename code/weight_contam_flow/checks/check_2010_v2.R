#' PURPOSE:
#'   Compare the 2010 v2 build (bug fixes #7, #8, Weld County smoking) with the
#'   delivered v1 files. Run section by section as the v2 pieces are rebuilt:
#'
#'     Section 1   after 02a_reset_block_group_tables.R + 02_intersect_census_pws.R
#'     Section 2   after 03_add_population_weights.R
#'     Section 3   after code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R
#'     Section 4   after code/covariates_prep/clean_smoking_prevalence_estimates.R
#'     Section 5   after 05_combine_covars.R
#'
#'   All with CENSUS_VINTAGE = 2010. Read-only: opens both DBs read-only and
#'   writes nothing. Hard failures use stopifnot(); comparisons just print.
#'   Expected changes are listed in documentation/v2_changes.md.
#' ==========================================================================

library(tidyverse)
library(duckdb)

Sys.setenv(CENSUS_VINTAGE = "2010")
source(here::here('code', 'weight_contam_flow', '_config.R'))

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

#' v1 and v2 versions of a file. The v2 tract files depend on the coverage cutoff
#' (tract_sfx, e.g. "_v2_cut50"): 50 by default, or set COVERAGE_CUTOFF = "70" first.
v1_v2 <- function(v1, v2_sfx = "_v2") {
  list(
    v1 = here::here(v1),
    v2 = here::here(str_replace(v1, "(\\.[a-z]+)$", paste0(v2_sfx, "\\1")))
  )
}


## =======================================================================
# 1. Intersection tables (v1 DB vs v2 DB) ----
## =======================================================================
#' Tract tables: copied unchanged. Block group tables: v2 must have every v1
#' pair (v1 never had a false match) plus the pairs SPATIAL_JOIN missed.

cli::cli_h1('1. Intersection tables')

stop_if_not_ready(here::here(db_path), "02a_reset_block_group_tables.R and 02_intersect_census_pws.R")

con_v1 <- dbConnect(duckdb(), here::here(db_path_2010_v1), read_only = TRUE)
con_v2 <- dbConnect(duckdb(), here::here(db_path), read_only = TRUE)

pair_tables <- c(
  'tract10_pws_v3_5070', 'ak_tract10_pws_v3_3338', 'hi_tract10_pws_v3_3759',
  'tract10_pws_v3_ntnc_5070', 'ak_tract10_pws_v3_ntnc_3338', 'hi_tract10_pws_v3_ntnc_3759',
  'block10_group_pws_v3_5070', 'ak_block10_group_pws_v3_3338', 'hi_block10_group_pws_v3_3759',
  'block10_group_pws_v3_ntnc_5070', 'ak_block10_group_pws_v3_ntnc_3338', 'hi_block10_group_pws_v3_ntnc_3759'
)

get_pairs <- function(con, tbl) {
  dbGetQuery(con, str_glue("SELECT DISTINCT GEOID, PWSID FROM {tbl}")) |> as_tibble()
}

pair_summary <-
  map(pair_tables, \(tbl) {
    p1 <- get_pairs(con_v1, tbl)
    p2 <- get_pairs(con_v2, tbl)
    tibble(
      table = tbl,
      pairs_v1 = nrow(p1),
      pairs_v2 = nrow(p2),
      lost = nrow(anti_join(p1, p2, by = join_by(GEOID, PWSID))),
      added = nrow(anti_join(p2, p1, by = join_by(GEOID, PWSID))),
      pwsid_v1 = n_distinct(p1$PWSID),
      pwsid_v2 = n_distinct(p2$PWSID)
    )
  }) |>
  list_rbind()

print(pair_summary, n = Inf, width = Inf)

#' Nothing lost anywhere; tract tables identical
stopifnot(all(pair_summary$lost == 0))
stopifnot(with(filter(pair_summary, str_detect(table, 'tract')), all(added == 0)))

#' Combined weighting tables rebuilt from the fixed block group tables
for (tbl in c('weighting.us_bg10_group_pws_v3', 'weighting.us_bg10_group_ntnc_v3')) {
  n_v1 <- dbGetQuery(con_v1, str_glue("SELECT count(*) AS n FROM {tbl}"))$n
  n_v2 <- dbGetQuery(con_v2, str_glue("SELECT count(*) AS n FROM {tbl}"))$n
  cli::cli_alert('{tbl}: v1 {format(n_v1, big.mark = ",")} rows | v2 {format(n_v2, big.mark = ",")} rows')
  stopifnot(n_v2 >= n_v1)
}

dbDisconnect(con_v1, shutdown = TRUE)
dbDisconnect(con_v2, shutdown = TRUE)


## =======================================================================
# 2. Weighted results (03) ----
## =======================================================================
#' Coverage and served population can only go up (#8), except where #7's
#' duplicate rows had inflated them. Contaminant values also change because v2
#' averages over only the systems with a value (documentation/v2_changes.md).
#' A tract is kept in v1 if its coverage is >= 50%, and in v2 if at least one
#' UCMR estimate passes the cutoff.

cli::cli_h1('2. Weighted results (03)')

tract_files <- v1_v2('data/results/weighted_tract_level_ucmr_contam_wide.csv', tract_sfx)
pws_files <- v1_v2('data/results/weighted_pws_level_ucmr_contam_wide.csv')
stop_if_not_ready(tract_files$v2, "03_add_population_weights.R")

tract <- map(tract_files, read_csv, col_types = cols(tract_geoid = col_character()))
pws <- map(pws_files, read_csv, show_col_types = FALSE)

tract$v1$kept <- coalesce(tract$v1$pws_coverage_proportion >= .5, FALSE)
tract$v2$kept <- tract$v2$n_ucmr_estimates > 0

imap(tract, \(dat, v) {
  dat |>
    summarise(
      version = v,
      n_tracts = n(),
      n_kept = sum(kept),
      pop_kept = sum(tract_total_pop[kept], na.rm = TRUE),
      served_pop = sum(ct_pop_pws, na.rm = TRUE)
    )
}) |>
  list_rbind() |>
  print(width = Inf)

cli::cli_alert(
  'Water systems in PWS output | v1: {n_distinct(pws$v1$PWSID)} | v2: {n_distinct(pws$v2$PWSID)} | only in v1: {length(setdiff(pws$v1$PWSID, pws$v2$PWSID))} | only in v2: {length(setdiff(pws$v2$PWSID, pws$v1$PWSID))}'
)

tract_cmp <-
  full_join(
    tract$v1 |> select(tract_geoid, cov_v1 = pws_coverage_proportion, pop_v1 = ct_pop_pws, kept_v1 = kept),
    tract$v2 |> select(tract_geoid, cov_v2 = pws_coverage_proportion, pop_v2 = ct_pop_pws, kept_v2 = kept),
    by = join_by(tract_geoid)
  ) |>
  mutate(
    kept_v1 = coalesce(kept_v1, FALSE),
    kept_v2 = coalesce(kept_v2, FALSE),
    cov_change = coalesce(cov_v2, 0) - coalesce(cov_v1, 0)
  )

tract_cmp |>
  summarise(
    only_in_v1 = sum(is.na(cov_v2)),
    only_in_v2 = sum(is.na(cov_v1)),
    coverage_changed = sum(abs(cov_change) > 1e-9),
    coverage_up_10pts = sum(cov_change > .1),
    coverage_down = sum(cov_change < -1e-9),
    enter_dataset = sum(!kept_v1 & kept_v2),
    leave_dataset = sum(kept_v1 & !kept_v2)
  ) |>
  print(width = Inf)

#' Served-population-weighted national means for a few analytes
analytes <- c('pfoa_3_medpws_weighted', 'pfos_3_medpws_weighted', 'chromium6_medpws_weighted', 'dioxane14_medpws_weighted')
imap(tract, \(dat, v) {
  dat |>
    filter(kept) |>
    summarise(across(all_of(analytes), \(x) weighted.mean(x, ct_pop_pws, na.rm = TRUE))) |>
    mutate(version = v, .before = 1)
}) |>
  list_rbind() |>
  print(width = Inf)


## =======================================================================
# 3. Arsenic & TTHM (Six-Year Review) ----
## =======================================================================

cli::cli_h1('3. Arsenic & TTHM')

syr_files <- v1_v2(file.path(covariate_dir, 'epa_6yr_review', 'weighted_tract_level_syr6_contam_wide.csv'), tract_sfx)
stop_if_not_ready(syr_files$v2, "code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R")

syr <- map(syr_files, read_csv, col_types = cols(tract_geoid = col_character()))

#' Same UCMR-system weights as 03, so same tracts and served population
stopifnot(setequal(syr$v2$tract_geoid, tract$v2$tract_geoid))
stopifnot(isTRUE(all.equal(
  syr$v2$ct_pop_pws_syr[match(tract$v2$tract_geoid, syr$v2$tract_geoid)],
  tract$v2$ct_pop_pws
)))
cli::cli_alert_success('v2: same tracts and served population as the v2 UCMR results')

imap(syr, \(dat, v) {
  dat |>
    summarise(
      version = v,
      n_tracts = n(),
      arsenic_wmean = weighted.mean(arsenic_fin_median_weighted, ct_pop_pws_syr, na.rm = TRUE),
      tthm_wmean = weighted.mean(tthm_fin_median_weighted, ct_pop_pws_syr, na.rm = TRUE)
    )
}) |>
  list_rbind() |>
  print(width = Inf)


## =======================================================================
# 4. Smoking (Weld County) ----
## =======================================================================
#' v2 = v1 plus Weld County, CO (08123, 19.1); every other county unchanged.

cli::cli_h1('4. Smoking')

smk_files <- v1_v2(file.path(covariate_dir, 'smoking_prevalence', 'clean_county_smoking_estimates.csv'))
stop_if_not_ready(smk_files$v2, "code/covariates_prep/clean_smoking_prevalence_estimates.R")

smk <- map(smk_files, read_csv, col_types = cols(GEOID10 = col_character(), STATEFP10 = col_character()))

cli::cli_alert('Counties | v1: {nrow(smk$v1)} | v2: {nrow(smk$v2)} | added: {toString(setdiff(smk$v2$GEOID10, smk$v1$GEOID10))}')
stopifnot(setequal(setdiff(smk$v2$GEOID10, smk$v1$GEOID10), '08123'))
stopifnot(length(setdiff(smk$v1$GEOID10, smk$v2$GEOID10)) == 0)

smk_same <- inner_join(smk$v1, smk$v2, by = join_by(GEOID10), suffix = c('_v1', '_v2'))
stopifnot(isTRUE(all.equal(smk_same$smoking_prev_v1, smk_same$smoking_prev_v2)))
cli::cli_alert_success('Every v1 county unchanged in v2')


## =======================================================================
# 5. Combined file (05) ----
## =======================================================================

cli::cli_h1('5. Combined file (05)')

fin_files <- v1_v2('data/results/ucmr_tract_exposure_covariates.csv', tract_sfx)
stop_if_not_ready(fin_files$v2, "05_combine_covars.R")

fin <- map(fin_files, read_csv, col_types = cols(tract_geoid = col_character(), co_geoid = col_character()))

stopifnot(!anyDuplicated(fin$v2$tract_geoid))
stopifnot(all(fin$v2$n_ucmr_estimates > 0))

cli::cli_alert('Tracts | v1: {nrow(fin$v1)} | v2: {nrow(fin$v2)}')
cli::cli_alert('Columns only in v1: {toString(setdiff(names(fin$v1), names(fin$v2)))}')
cli::cli_alert('Columns only in v2: {toString(setdiff(names(fin$v2), names(fin$v1)))}')

#' Apart from the UCMR 5 names (fts62_5_5 -> fts62_5 etc.) and the new
#' n_ucmr_estimates, same columns in the same order
stopifnot(identical(
  str_replace(names(fin$v1), '_5_5', '_5'),
  setdiff(names(fin$v2), 'n_ucmr_estimates')
))

#' Weld County tracts now have a smoking value
fin$v2 |>
  filter(co_geoid == '08123') |>
  summarise(weld_tracts = n(), with_smoking = sum(!is.na(smoking_prev))) |>
  print()

#' Missing share and population-weighted mean per covariate
covar_cols <- c(
  'medhhinc', 'pov_allage', 'pct_hsplus', 'pop_density_sqkm',
  'arsenic_fin_median_weighted', 'tthm_fin_median_weighted',
  'tree_can', 'ndvi_mean', 'mean_pm25_value', 'smoking_prev'
)

imap(fin, \(dat, v) {
  dat |>
    summarise(across(
      all_of(covar_cols),
      list(
        na = \(x) mean(is.na(x)),
        wmean = \(x) weighted.mean(x, tract_total_pop, na.rm = TRUE)
      )
    )) |>
    mutate(version = v, .before = 1)
}) |>
  list_rbind() |>
  pivot_longer(-version) |>
  pivot_wider(names_from = version, values_from = value) |>
  print(n = Inf)
