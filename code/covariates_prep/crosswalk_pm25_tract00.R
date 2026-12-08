#' PURPOSE: Move the 2008 annual PM2.5 downscaler means from 2010 tracts onto
#' 2000 tracts (2000 vintage only).
#'
#' Input:  data/covariates/pm25_downscaler/pm25_2008_tract10.csv
#'         (get_2008_pm25_data.R: mean of every 2008 daily value per 2010 tract)
#' Output: data/covariates_tr2000/pm25_downscaler/pm25_2008_tract00.csv
#'
#' Method: the HEAT study's population-weighted 2010 -> 2000 tract crosswalk and
#' reweighting (prepare_heat_study_dat: code/geo/02_build_xwalk_block_pop.R
#' and code/downscaler/02_reweight_aq_values.R), applied to one annual value per
#' tract instead of seasonal means:
#'
#'   value_00 = sum(value_10 * w_avg) / sum(w_avg where value_10 isn't missing)
#'
#' w_avg = 2010 block population in the 2010 x 2000 tract piece / 2000 tract
#' total, so the weights sum to 1 within each 2000 tract. pm25_w_coverage is the
#' share of that weight with a PM2.5 value (1 = every piece had data).
#'
#' The downscaler covers the contiguous US only, so AK / HI tracts have no
#' PM2.5, the same as in the 2010 dataset.
#' ==========================================================================

library(tidyverse)
library(arrow)

source(here::here('code', 'weight_contam_flow', '_config.R'))

if (census_vintage != "2000") {
  stop("Only needed for the 2000 vintage: 2010 uses pm25_2008_tract10.csv directly.")
}


## =======================================================================
# 1. Crosswalk: copy from the HEAT repo once ----
## =======================================================================
#' Kept in this project's data/ so the build doesn't depend on the HEAT repo
#' staying where it is.

xwalk_src <-
  'C:/git/prepare_heat_study_dat/data_prep/geo/xwalk_tract10_tract00_pop.parquet'

xwalk_path <- here::here(
  'data',
  'source_data',
  'crosswalks',
  'xwalk_tract10_tract00_pop.parquet'
)

if (!file.exists(xwalk_path)) {
  fs::dir_create(dirname(xwalk_path))
  fs::file_copy(xwalk_src, xwalk_path)
  cli::cli_alert_success('Copied crosswalk to {xwalk_path}')
}

xwalk <-
  read_parquet(xwalk_path, col_select = c(geoid10, geoid00, w_avg))

#' Weights should sum to 1 within each 2000 tract
stopifnot(
  all(abs(summarise(xwalk, s = sum(w_avg), .by = geoid00)$s - 1) < 1e-6)
)


## =======================================================================
# 2. 2008 annual PM2.5 on 2010 tracts ----
## =======================================================================

pm25_10 <-
  read_csv(
    here::here(
      'data',
      'covariates',
      'pm25_downscaler',
      'pm25_2008_tract10.csv'
    ),
    col_types = cols(GEOID10 = col_character())
  )

stopifnot(!anyDuplicated(pm25_10$GEOID10))


## =======================================================================
# 3. Reweight onto 2000 tracts ----
## =======================================================================

pm25_00 <-
  xwalk |>
  left_join(pm25_10, by = c('geoid10' = 'GEOID10')) |>
  summarise(
    #' Coverage first: later summarise arguments see the summarised columns
    pm25_w_coverage = sum(if_else(is.na(mean_pm25_value), 0, w_avg)),
    across(
      c(mean_pm25_value, mean_pm25_sd),
      \(x) {
        sum(x * w_avg, na.rm = TRUE) /
          sum(if_else(is.na(x), 0, w_avg), na.rm = TRUE)
      }
    ),
    .by = geoid00
  ) |>
  relocate(pm25_w_coverage, .after = last_col()) |>
  #' 0 / 0 (no piece has data) gives NaN: make it a plain NA
  mutate(across(c(mean_pm25_value, mean_pm25_sd), \(x) if_else(is.nan(x), NA, x))) |>
  rename(GEOID00 = geoid00)

cli::cli_alert_info(
  '{nrow(pm25_00)} 2000 tracts | no PM2.5: {sum(is.na(pm25_00$mean_pm25_value))} | partial coverage (< 1): {sum(pm25_00$pm25_w_coverage < 0.999)}'
)


## =======================================================================
# 4. Write ----
## =======================================================================

pm25_out_dir <- here::here(covariate_dir, 'pm25_downscaler')
fs::dir_create(pm25_out_dir)

write_csv(
  pm25_00,
  file.path(pm25_out_dir, 'pm25_2008_tract00.csv')
)
