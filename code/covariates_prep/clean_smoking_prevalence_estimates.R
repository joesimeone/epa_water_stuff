#' PURPOSE:
#'   We have a pretty messy xlsx table from the data associated with this
#'   paper on deriving county level estimates of smoking prevalence:
#'   https://pmc.ncbi.nlm.nih.gov/articles/PMC3987818/#_ad93_
#'
#'   This script cleans them up and adds county geoids so that
#'   we can add them to our water contaminants tract level data
#'
#'   Census vintage comes from code/weight_contam_flow/_config.R. The paper's
#'   counties are 2010-era, so names are always matched to 2010 TIGER counties.
#'   For 2000 tracts the result is then re-keyed to 2000 county FIPS (see the
#'   end of the script).
#'  ======================================================================

library(tidyverse)
library(readxl)
library(tigris)

source(here::here('code', 'weight_contam_flow', '_config.R'))

# Restart R here
options(tigris_use_cache = TRUE)

co_2010_info <-
  counties(year = 2010) |>
  sf::st_drop_geometry()

co_smoking_raw <-
  readxl::read_xlsx(
    here::here(
      'data',
      'covariates',
      'smoking_prevalence',
      'county_modeled_total_smoking_prevalence.xlsx'
    ),
    sheet = 'appendix_table_3_all_smoking_re',
    skip = 3
  ) |>
  janitor::clean_names()


## =======================================================================
# Extract point estimates & confidence intervals  -----
## =======================================================================
#' Estimates are stored in a string that corresponds to a point estimate,
#' upper confidence interval and lower confidence interval. We want these
#' as numbers, this step extracts them
#' =======================================================================

co_smoking <-
  co_smoking_raw |>
  select(
    county,
    sex,
    x2008
  ) |>
  fill(county) |>
  filter(
    sex == 'Both'
  ) |>
  mutate(
    smoking_prev = str_extract(x2008, "\\d+\\.?\\d*(?=\\s*\\()"),
    smoking_prev_lower = str_extract(x2008, "(?<=\\()\\d+\\.?\\d*(?=,)"),
    smoking_prev_upper = str_extract(x2008, "(?<=,)\\d+\\.?\\d*(?=\\))")
  ) |>
  mutate(
    smoking_prev = as.numeric(smoking_prev),
    smoking_prev_lower = as.numeric(smoking_prev_lower),
    smoking_prev_upper = as.numeric(smoking_prev_upper),
    state_abb = str_extract(county, "[A-Z]{2}$")
  ) |>
  select(
    -sex,
    -x2008
  )

## =======================================================================
# Get GEOIDs for each named county ----
## =======================================================================
#' 2 Other mild issues to work throug with the data
#'    1. The paper's dataset doesn't have GEOIDs corresponding to county names.
#'       Closest corresponding field in {tigris} data is NAMELSAD10, which
#'       we'll use to get GEOID in the data
#'    2. There are a handful of counties that are combined in the dataset
#'       We'll deal with this crudely, by assigning each county the same exposure
#' ========================================================================

#' Join non-problematic counties | Fix up join key
co_smoking <-
  co_smoking |>
  mutate(
    county_name_clean = str_remove(county, ','),
    county_name_clean = str_remove(county_name_clean, state_abb),
    county_name_clean = trimws(county_name_clean)
  )

#' Add fips code and state abbreviation to tigris data
state_fips <- fips_codes |>
  as_tibble() |>
  distinct(state, state_code, state_name) |>
  rename(state_abb = state, fips = state_code)

#' Fix a few problematic keys
co_2010_info <-
  co_2010_info |>
  left_join(
    state_fips,
    by = c('STATEFP10' = 'fips')
  ) |>
  mutate(
    NAMELSAD10 = str_replace(NAMELSAD10, 'city', 'City'),
    NAMELSAD10 = str_replace(
      NAMELSAD10,
      "Do\xf1a Ana County",
      "Dona Ana County"
    )
  )


#' Join smoking prevalence with tigris data
co_smoking_indep_co <-
  co_smoking |>
  filter(
    !str_detect(county, '/')
  ) |>
  left_join(
    co_2010_info,
    by = join_by(county_name_clean == NAMELSAD10, state_abb == state_abb)
  )


#' Fix the combined counties  -----
#'
#' 1. Split each combined group into one row per county around the / delimiter.
#'    separate_longer_delim() handles any number of counties. (This used to
#'    split into 4 fixed columns, which silently dropped the 5th county of the
#'    Adams/Boulder/Broomfield/Jefferson/Weld, CO group, leaving Weld County
#'    without an estimate.)
#'
#' 2. Clean up join key
#'
#' 3. Rename county so that we can combine with rest of data
co_combined_long <-
  co_smoking |>
  filter(str_detect(county, '/')) |>
  separate_longer_delim(county, delim = '/') |>
  rename(county_part = county) |>
  select(
    county_part,
    smoking_prev,
    smoking_prev_lower,
    smoking_prev_upper,
    state_abb
  ) |>
  mutate(
    county_name_clean = str_remove(county_part, ','),
    county_name_clean = str_remove(county_name_clean, state_abb),
    county_name_clean = trimws(county_name_clean)
  ) |>
  left_join(
    co_2010_info,
    by = join_by(county_name_clean == NAMELSAD10, state_abb == state_abb)
  ) |>
  rename(county = county_part)


co_smoking_fin <-
  rbind(co_smoking_indep_co, co_combined_long) |>
  select(
    GEOID10,
    county_name_clean,
    STATEFP10,
    smoking_prev,
    smoking_prev_lower,
    smoking_prev_upper
  )

#' Every 2010 county should have exactly one estimate
stopifnot(!anyNA(co_smoking_fin$GEOID10))
stopifnot(!anyDuplicated(co_smoking_fin$GEOID10))
cli::cli_alert_success('{nrow(co_smoking_fin)} 2010 counties with an estimate')


## ==============================================================
# Re-key to 2000 counties (2000 vintage only) ----
## ==============================================================
#' 2000 and 2010 county FIPS codes are the same except for four 2000 counties
#' that no longer existed by 2010. Each gets the estimate of the 2010 county
#' that took it over:
#'   51560 Clifton Forge city, VA -> 51005 Alleghany County (merged in 2001)
#'   02201 Prince of Wales-Outer Ketchikan, AK -> 02198 Prince of Wales-Hyder
#'   02232 Skagway-Hoonah-Angoon, AK -> 02230 Skagway
#'   02280 Wrangell-Petersburg, AK -> 02275 Wrangell
#' For the three AK areas, every successor county (02198 / 02130, 02230 / 02105,
#' 02275 / 02195) sits in the same combined group in the paper, so they share
#' one estimate and the choice of successor doesn't matter.
#' (Broomfield, CO was created in 2001; in 2000 its area is in Adams, Boulder,
#' Jefferson and Weld, which share the same estimate.)

if (census_vintage == "2010") {
  co_smoking_out <- co_smoking_fin
} else {
  co00_successor <- c(
    '51560' = '51005',
    '02201' = '02198',
    '02232' = '02230',
    '02280' = '02275'
  )

  co_2000_info <-
    counties(year = 2000) |>
    sf::st_drop_geometry() |>
    filter(STATEFP00 %in% state_fips$fips[state_fips$fips <= '56']) |>
    select(
      GEOID00 = CNTYIDFP00,
      county_name_clean = NAMELSAD00,
      STATEFP00
    )

  co_smoking_out <-
    co_2000_info |>
    mutate(GEOID10 = coalesce(co00_successor[GEOID00], GEOID00)) |>
    left_join(
      co_smoking_fin |>
        select(GEOID10, smoking_prev, smoking_prev_lower, smoking_prev_upper),
      by = 'GEOID10'
    ) |>
    select(-GEOID10)

  #' Every 2000 county (50 states + DC) should have an estimate
  stopifnot(!anyNA(co_smoking_out$smoking_prev))
  stopifnot(!anyDuplicated(co_smoking_out$GEOID00))
  cli::cli_alert_success(
    '{nrow(co_smoking_out)} 2000 counties with an estimate ({length(co00_successor)} via a 2010 successor)'
  )
}


## ==============================================================
# Export Data ---
## ==============================================================
#' 2010: data/covariates/smoking_prevalence/clean_county_smoking_estimates.csv
#' 2000: data/covariates_tr2000/smoking_prevalence/clean_county_smoking_estimates_tr2000.csv
#'       (county key column is GEOID00 / STATEFP00 instead of GEOID10 / STATEFP10)

smoking_out_dir <- here::here(covariate_dir, 'smoking_prevalence')
fs::dir_create(smoking_out_dir)
smoking_out_file <- file.path(
  smoking_out_dir,
  str_glue('clean_county_smoking_estimates{out_sfx}.csv')
)

write_csv(co_smoking_out, smoking_out_file)
