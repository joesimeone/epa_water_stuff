# =============================================================================
# Converting tract (and, for 2000, block group) geometries to parquet
# =============================================================================

#' Problem: Tract geometries and water data can be a little cumbersome to work with
#' and live in different formats and places. Water data lives in a geodatabase.
#' Tract data lives online. While we can use {sf} to deal with this, I want to try
#' to create some consistency in file type and increase speed of intersection ooperations downstream

#' Solution: Using{sfarrow}, we can write all files to parquet, which will shrink file sizes
#' and should help increase the speed of our code. Moreover, this means that we don't have
#' to keep pulling down or caching the tract data that we get from tidy census
#'
#' Vintage notes (see _config.R):
#'   2010: tracts only. 2010 block groups come from Amber's merged_blockgroups.shp,
#'         which was itself built with get_decennial(geometry = TRUE).
#'   2000: tracts AND block groups, both from get_decennial(year = 2000, sumfile = "sf1").
#'         Defaults to the 2000 cartographic boundary (cb, "*_d00") files, matching how
#'         the 2010 tracts / block groups were built.
#' ================================================================================

library(tidycensus)
library(tidyverse)
library(sf)
library(geoarrow)
library(sfarrow)

source(here::here('code', 'weight_contam_flow', '_config.R'))

if (Sys.getenv("CENSUS_API_KEY") == "") {
  stop(
    "CENSUS_API_KEY isn't set in this session. Load it first, e.g. ",
    "readRenviron('C:/Users/js5466/OneDrive - Drexel University/Documents/.Renviron')"
  )
}

## Let's us iterate over states
state_args <- c(state.abb, 'DC')

tract_dir <- here::here('data', 'source_data', 'census_boundaries', 'tracts')

bg_dir <- here::here('data', 'source_data', 'census_boundaries', 'block_groups')

## ===========================================================================
# Helper | Pull one geography for every state, caching each state ----
## ===========================================================================

#' Writing each state to its own parquet means a dropped connection or API hiccup
#' halfway through doesn't cost the states that already finished. Re-running skips
#' any state whose file already exists.
pull_decennial_by_state <- function(geography, year, cache_dir) {
  fs::dir_create(cache_dir)

  walk(state_args, \(state) {
    state_file <- file.path(cache_dir, str_glue('{state}.parquet'))

    if (file.exists(state_file)) {
      cli::cli_alert('{geography} {state} already pulled, skipping')
      return(invisible())
    }

    cli::cli_alert('importing {geography} {state}:')

    args <- list(
      geography = geography,
      variables = "P001001",
      state = state,
      geometry = TRUE,
      year = year
    )

    if (year == 2000) {
      args$sumfile <- "sf1"
    }

    state_dat <-
      purrr::insistently(
        \() do.call(get_decennial, args),
        rate = purrr::rate_backoff(pause_base = 5, max_times = 4)
      )()

    if (year == 2000) {
      state_dat <- st_set_crs(state_dat, 4269) # cb d00 files have no .prj
    }

    st_write_parquet(state_dat, state_file)
  })

  list.files(cache_dir, pattern = "\\.parquet$", full.names = TRUE) |>
    map(st_read_parquet) |>
    list_rbind() |>
    st_as_sf()
}

## ===========================================================================
# Second Battle | Build US Tract - Population Parquet Files  ----
## ===========================================================================

## NOTE: This takes a while... It's pulling every US tract down from census / tigris
all_tracts <-
  pull_decennial_by_state(
    geography = "tract",
    year = as.numeric(census_vintage),
    cache_dir = file.path(tract_dir, str_glue('by_state_{vint}'))
  )

stopifnot(all(nchar(all_tracts$GEOID) == 11))

## =============================================================================
# Write Files  -----
## =============================================================================

st_write_parquet(
  all_tracts,
  file.path(tract_dir, str_glue('tract{vint}_national.parquet'))
)

## =============================================================================
# 2000 only | Block groups  -----
## =============================================================================
#' 2010 block groups come from Amber's merged_blockgroups.shp (see 01 scripts).
#' For 2000 we build the equivalent here. Same columns as hers:
#' GEOID (12 chars), NAME, variable, value (population), geometry.

if (census_vintage == "2000") {
  all_bgs <-
    pull_decennial_by_state(
      geography = "block group",
      year = 2000,
      cache_dir = file.path(bg_dir, str_glue('by_state_{vint}'))
    )

  stopifnot(all(nchar(all_bgs$GEOID) == 12))

  st_write_parquet(
    all_bgs,
    file.path(bg_dir, str_glue('bg{vint}_national.parquet'))
  )
}
