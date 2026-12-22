#' Purpose:
#'    To join tract level UCMR contaminant exposure estimates with covariates
#'    from Anneclaire's R21 proposal. Proposal will be in root of directory I think
#'
#' Covariate Sources:
#'    1. ACS 5-year ending in 2010 (2008 as midpoint) | {tidycensus} | tract level
#'       (2000 vintage: 2005-2009 5-year ACS, the last release on 2000 tracts)
#'    2. Arsenic and TTHM from EPA 6-year review data 2-4 | tract level:
#'       https://www.epa.gov/dwsixyearreview/six-year-review-3-compliance-monitoring-data-2006-2011
#'    3. Tree canopy cover from MLRC Land cover dataset | tract level:
#'       https://www.mrlc.gov/
#'    4. NDVI Green space measure -- pulled down using Michelle's GEE code | tract
#'       See companion documentation in data's subdirectory for more information
#'    5. pm25 downscaler estimates from EPA | tract
#'       https://www.epa.gov/hesc/rsig-related-downloadable-data-files
#'       (2000 vintage: crosswalked from 2010 tracts, see crosswalk_pm25_tract00.R)
#'    6. smoking prevalence estimates from Dwyer-Lindgren et al | county
#'       retrieved from https://pmc.ncbi.nlm.nih.gov/articles/PMC3987818/#_ad93_
#'
#' Census vintage:
#'    Reads _config.R. Inputs are covariate_files (under covariate_dir) and the
#'    results file with tract_sfx; the output gets tract_sfx too ("_v2_cut50" for
#'    2010 at the 50% cutoff, "_tr2000_cut70" for 2000 at 70%), so no run touches
#'    the delivered 2010 (v1) file. Run once per cutoff (COVERAGE_CUTOFF).
#'    Column names follow each source (e.g. aland10 / aland00, statefp10 /
#'    statefp00).
#'
#' For more information, see readme file in root of directory and scripts used
#' to clean each of these measures. In code/covariates_prep
#' ==========================================================================

library(tidyverse)

source(here::here('code', 'weight_contam_flow', '_config.R'))


## =======================================================================
# 1. Imports ----
## =======================================================================

# 1.1 Main Datasets ----------------------------------------------------------
contam_tract_level <-
  read_csv(
    here::here(
      'data',
      'results',
      str_glue('weighted_tract_level_ucmr_contam_wide{tract_sfx}.csv')
    ),
    col_types = cols(tract_geoid = col_character())
  )


# 1.2 covariates ---------------------------------------------------------
#' Exactly the files listed in _config.R (covariate_files), in that order.
#' For 2010 the v1 arsenic / TTHM and smoking files sit next to the _v2 ones,
#' so reading "every CSV in the folder" would pick up both.
files <- file.path(here::here(covariate_dir), covariate_files)

if (!all(file.exists(files))) {
  stop(
    "Missing covariate files (run their prep scripts first):\n",
    str_c("  ", files[!file.exists(files)], collapse = "\n"),
    call. = FALSE
  )
}

cli::cli_alert_info("Covariate files:")
cli::cli_bullets(set_names(basename(files), "*"))

#' ID columns read as character so leading zeros (e.g. Alabama 01...) survive
covar_ds <-
  map(files, \(f) {
    read_csv(
      f,
      col_types = cols(
        .default = col_guess(),
        GEOID = col_character(),
        GEOID00 = col_character(),
        GEOID10 = col_character(),
        tract_geoid = col_character(),
        GISJOIN = col_character(),
        STATEFP00 = col_character(),
        STATEFP10 = col_character()
      )
    )
  }) |>
  suppressWarnings() |> # named parsers for ID columns a file doesn't have
  set_names(basename(files))


## =======================================================================
# 2. Apply coverage flags / misc. filters to water system data ----
## =======================================================================
#' 03 already applied the coverage cutoff to each estimate:
#'    Do the systems with a value for this contaminant serve at least 50% (or
#'    70%) of the tract's total population?
#' Here we drop tracts where every weighted UCMR estimate is missing. Arsenic and
#' TTHM don't count: a tract with only those is dropped.
#' ===========================================================================

#' Tract types from the tract code (characters 6-11 of the GEOID).
#'   2010: 99xxxx water, 98xxxx special land use, 94xxxx American Indian area.
#'   2000: those ranges are ordinary populated tracts (see check_tr2000_build.R
#'         section 2: applying them would drop ~11.6M people). Water-only tracts
#'         are coded 000000 and have zero population, and there's no special
#'         land use code, so only 000000 is flagged.
classify_tract <- function(tract_geoid) {
  tract_code <- as.numeric(str_sub(tract_geoid, 6, 11))

  if (census_vintage == "2010") {
    case_when(
      tract_code >= 990000 & tract_code <= 999800 ~ "water",
      tract_code >= 980000 & tract_code <= 989999 ~ "special_land_use",
      tract_code >= 940000 & tract_code <= 949999 ~ "american_indian_area",
      TRUE ~ "standard"
    )
  } else {
    case_when(
      tract_code == 0 ~ "water",
      TRUE ~ "standard"
    )
  }
}


# 2.1 Apply filters ------------------------------------------------------

#' Replaces the old pws_coverage_proportion >= .5 filter. Every tract that one
#' dropped is dropped here too (checks/check_cutoffs_50_vs_70.R).
#' 2010: 67,278 tracts to 53,990 at 50% and 49,191 at 70%.
#' 2000: 60,200 tracts to 48,096 at 50% and 43,934 at 70%.

contam_tract_fin <-
  contam_tract_level |>
  filter(n_ucmr_estimates > 0)


# 2.2 Sidequest - compare filtered data to original dat for coverage -----

st_tract_totals <-
  contam_tract_level |>
  mutate(
    st_fips = substr(tract_geoid, 1, 2)
  ) |>
  summarise(
    n_og = n(),
    .by = st_fips
  ) |>
  arrange(st_fips)

st_fin_cov <-
  contam_tract_fin |>
  mutate(
    st_fips = substr(tract_geoid, 1, 2)
  ) |>
  summarise(
    n_post_filter = n(),
    .by = st_fips
  ) |>
  arrange(st_fips)

#' In each state, what proportion of tracts do we keep in
#' the dataset after the cutoff?
st_fin_cov |>
  left_join(st_tract_totals, by = join_by(st_fips)) |>
  mutate(pct_included = n_post_filter / n_og) |>
  print(n = Inf)


# remove special use / water tacts ---------------------------------------
#' How many special use and water tracts are in our dataset after it's been
#' filtered down?

contam_tract_fin |>
  mutate(tract_type = classify_tract(tract_geoid)) |>
  summarise(
    n = n(),
    .by = tract_type
  ) |>
  print()

#' Remove the special use tracts (2010 only; 2000 has none)
contam_tract_fin <-
  contam_tract_fin |>
  filter(classify_tract(tract_geoid) != 'special_land_use')


## =======================================================================
# 3 Clean up covariates list ----
## =======================================================================
#' Here, we'll join tract level covariates -  acs variables, tree canopy cover,
#' pm25 exposure. Then we'll join county level variable (smoking prevalence)

#' Line up Michelle's ndvi tract GISJOIN code with regular tract identifier.
#' NHGIS GISJOIN: "G" + state (2) + "0" + county (3) + "0" + tract (6).
#' The 2000 GEE export also carries GEOID, which must agree with GISJOIN; the
#' GEE-only columns (system:index, .geo) are dropped.
gisjoin_to_geoid <- function(gisjoin) {
  str_c(
    str_sub(gisjoin, 2, 3), # state
    str_sub(gisjoin, 5, 7), # county (skip the "0" at position 4)
    str_sub(gisjoin, 9, 14) # tract
  )
}

ndvi_name <- names(covar_ds)[map_lgl(covar_ds, \(d) 'GISJOIN' %in% names(d))]
stopifnot(length(ndvi_name) == 1)

covar_ds[[ndvi_name]] <-
  covar_ds[[ndvi_name]] |>
  mutate(GEOID_gisjoin = gisjoin_to_geoid(GISJOIN))

if ('GEOID' %in% names(covar_ds[[ndvi_name]])) {
  stopifnot(with(covar_ds[[ndvi_name]], identical(GEOID, GEOID_gisjoin)))
}

covar_ds[[ndvi_name]] <-
  covar_ds[[ndvi_name]] |>
  select(-any_of(c('GEOID', 'system:index', '.geo'))) |>
  rename(GEOID = GEOID_gisjoin) |>
  relocate(GEOID, GISJOIN)


#' Rename county smoking codes to something else not clash with tracts

smoking_name <- str_subset(names(covar_ds), '^clean_county_smoking_estimates')
stopifnot(length(smoking_name) == 1)

#' Store so we can deal with joins separately
county_smoking_csv <-
  covar_ds[[smoking_name]] |>
  rename(co_geoid = !!sym(str_glue('GEOID{vint}')))

stopifnot(!anyDuplicated(county_smoking_csv$co_geoid))


#' 3.1 Line up tract_geoid names to make reduce / left join simpler ----
#' Each tract file has exactly one of these as its tract ID.

covar_ds_tract <- covar_ds[names(covar_ds) != smoking_name]

tract_id_cols <- c('tract_geoid', 'GEOID', str_glue('GEOID{vint}'))

covar_ds_tract <-
  imap(covar_ds_tract, function(dat, file_name) {
    id_col <- intersect(tract_id_cols, names(dat))

    if (length(id_col) != 1) {
      stop(file_name, ": expected one tract ID column, found ", length(id_col))
    }

    dat <- dat |> rename(tract_geoid = !!sym(id_col))

    stopifnot(all(nchar(dat$tract_geoid) == 11))
    stopifnot(!anyDuplicated(dat$tract_geoid))

    dat
  })


# 3.2 Join covariates into one dataset  --------------------------------

#' Join tract level covariates into one dataframe, starting from the tracts in
#' the contaminant file. Starting from the first covariate file (ACS) instead
#' would drop every covariate for tracts missing from ACS (29 tracts in 2000;
#' none in 2010, where the result is identical either way).
#' (year.x / year.y are the tree canopy and NDVI years, both 2008)
tract_spine <- contam_tract_fin |> select(tract_geoid)

tract_covars_ds <-
  reduce(covar_ds_tract, ~ left_join(.x, .y, by = join_by(tract_geoid)), .init = tract_spine) |>
  select(-any_of(c('year.x', 'year.y', 'st_fips'))) |>
  mutate(co_geoid = substr(tract_geoid, 1, 5))

#' Join smoking prevalence county data to tract measures
covars_fin <-
  tract_covars_ds |>
  left_join(county_smoking_csv, by = join_by(co_geoid))


# 3.3 Deal with water tracts and special use -----------------------------

covars_fin <-
  covars_fin |>
  mutate(
    tract_code = as.numeric(str_sub(tract_geoid, 6, 11)),
    tract_type = classify_tract(tract_geoid)
  )

#' How many special use tracts?
covars_fin |>
  summarise(n = n(), .by = tract_type) |>
  print()

covars_fin <-
  covars_fin |>
  filter(!tract_type %in% c('water', 'special_land_use'))


# 4 Join main dataset to covariates  --------------------------------------

ucmr_exposure_fin <-
  contam_tract_fin |>
  left_join(covars_fin, by = join_by(tract_geoid)) |>
  janitor::clean_names()

stopifnot(nrow(ucmr_exposure_fin) == nrow(contam_tract_fin))

#' UCMR 5 analytes that share a name with no UCMR 3 version get a _5 suffix.
#' The lookahead keeps this idempotent: re-running the chunk interactively
#' won't produce fts62_5_5 etc.
ucmr_5_patterns <-
  c('fts62', 'pfba', 'pfhxa', 'pfpea')

ucmr_5_regex <- str_c("(", str_c(ucmr_5_patterns, collapse = "|"), ")(?!_5)")

ucmr_exposure_fin <-
  ucmr_exposure_fin |>
  rename_with(
    \(x) str_replace(x, ucmr_5_regex, "\\1_5"),
    .cols = matches(ucmr_5_regex, perl = TRUE)
  ) |>
  rename_with(\(x) str_replace(x, 'pws', 'cws'), .cols = everything())


# 5 export ---------------------------------------------------------------
out_file <-
  here::here('data', 'results', str_glue('ucmr_tract_exposure_covariates{tract_sfx}.csv'))

cli::cli_alert_info(
  "Writing {nrow(ucmr_exposure_fin)} tracts x {ncol(ucmr_exposure_fin)} columns to {out_file}"
)

write_csv(
  ucmr_exposure_fin,
  out_file,
  na = ""
)
