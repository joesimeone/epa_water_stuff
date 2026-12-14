#' PURPOSE:
#'   Apply Areal weights to Anneclaire's public water system
#'   ucmr data. We use the intersection area of a block group
#'   and water system to re-calculate population spread across the o
#'   overlap area.
#'
#'   Once that's done, we create 2 sets of population weights:
#'     1. tract level contaminant exposure, reweighted by our estimate
#'        of a given proportion of a tract served by a water system /
#'        the number of total people in the tract served by any water system
#'     2. Water system level contaminant exposure reweighted by our estimate
#'        of the people within a tract served by a water system / the total
#'        number of people the water system serves. Here, all weights wind
#'        up summing to 1, so I'm pretty sure it just reproduces the initial
#'        exposure estimate of a water system
#'
#'    Output:
#'     1. Tract level ucmr contaminant exposure where at least 10% of the tract's
#'        total population is served by a water system.
#'     2. Water system level ucmr contaminant exposure, where at least 10% of the
#'        intersecting tracts' total population is served by a water system.
#'

# Imports ----------------------------------------------------------------
library(sf)
library(tidyverse)
library(duckdb)

source(here::here('code', 'weight_contam_flow', '_config.R'))

#' Vintage-specific table / column names (see _config.R)
us_tract_pws_tbl <- str_glue('weighting.us_tract{vint}_pws_v3')
us_bg_pws_tbl <- str_glue('weighting.us_bg{vint}_group_pws_v3')
bg_area_col <- str_glue('block{vint}_group_5070_area')
tract_area_col <- str_glue('tract{vint}_5070_area')


con <- dbConnect(
  duckdb(),
  db_path,
  read_only = TRUE
)

#dbExecute(con, "LOAD spatial;")

dbListTables(con)

tbl(con, us_tract_pws_tbl) |> filter(st_fips == '11')

#' NOTE: this used to read data/source_data/epa_water/epa_ucmr/bg10_pwsid_ucmr_dat.csv
#' (from 00b_prepare_ucmr_dat.R) into `pws_dat`, but `pws_dat` was never used below.
#' Dropped so the script doesn't depend on a 2010-only file.

ucmr_combo_dat <-
  haven::read_sas(
    file.path(shared_dir, 'ucmrcombined_pwscoded.sas7bdat')
  )

tract_basic <-
  tbl(con, us_tract_pws_tbl) |>
  select(GEOID, PWSID) |>
  collect()

## Water systems with actual contaminant info |
#' Use this as filter down stream to prevent population weight denominators from being
#' inflated.
pwsid_w_contam <-
  ucmr_combo_dat |>
  semi_join(tract_basic, by = "PWSID") |>
  distinct(PWSID) |>
  pull()

## ========================================================================
# Derive Population Estimates & Weights -----
## ========================================================================

#' Pulling in hawaii & alaska to add population estimates to tract object
ak_tract_tbl <- tbl(con, str_glue('ak_tract{vint}_3338')) |>
  select(GEOID, tract_total_pop = value) |>
  collect()
hi_tract_tbl <- tbl(con, str_glue('hi_tract{vint}_3759')) |>
  select(GEOID, tract_total_pop = value) |>
  collect()

## Total Tract Population (Free of any intersections) | Corresponds to Ambers {ct_pop / ct_total_pop}
ct_pop_joe <-
  tbl(con, str_glue('tract{vint}_5070')) |>
  select(GEOID, tract_total_pop = value) |>
  collect() |>
  rbind(ak_tract_tbl, hi_tract_tbl) |>
  as_tibble() |>
  arrange(GEOID)

# =========================================================================
## Areal Interpolation Weights:
#' =========================================================================
#'   1. Divide overlap area of census block and intersected water system / block's total land area
#'   2. Summarize this to the tract & water system level
#'
#'
#' Idea: To get some sense of how the population might be distributed across water system & tract
#' boundaries

#' Duplicate-row fix ----
#' Six PWSIDs have several IDENTICAL rows in the water system tables:
#'   VA5019052 (x8), IA2573701 (x3), MT0001923, FL1190789, FL1070685, FL6580531 (x2)
#' 01's duplicate-PWSID fix uses group_by(PWSID) |> mutate(geom = st_union(geom)),
#' which gives every copy the combined geometry but keeps every row. 02 then
#' intersects each copy, so summing overlap_area per block group x PWSID counted
#' that system's overlap once per copy (e.g. 8x for Bedford Regional Water
#' Authority, giving block group weights up to ~6.5). Every other PWSID has exactly
#' one row, so dropping exact repeats here is safe and leaves them unchanged.
bg_pws_dedup <-
  tbl(con, us_bg_pws_tbl) |>
  filter(PWSID %in% pwsid_w_contam) |>
  select(
    GEOID,
    PWSID,
    overlap_area,
    value,
    block_group_area = !!sym(bg_area_col)
  ) |>
  distinct()

## Inputs used as the weights (I'm just excluding from the actual summary step)
## so that I can load them if I need to: call collect() on raw_wgts if need to see / verify
raw_wgts <-
  bg_pws_dedup |>
  group_by(GEOID, PWSID) |>
  summarise(
    overlap_area = sum(overlap_area),
    value = first(value),
    block_group_area = first(block_group_area),
    .groups = "drop"
  ) |>
  mutate(
    tract_geoid = substr(GEOID, 1, 11),
    wgt = overlap_area / block_group_area
  ) |>
  group_by(GEOID) |> # within each block
  mutate(
    wgt_sum = sum(wgt),
    wgt_normalized = if_else(wgt_sum > 1, wgt / wgt_sum, wgt) # only normalize if actually over 1
  ) |>
  ungroup() |>
  mutate(bg_wgt_pop = value * wgt_normalized)

#' Reweighted Population Scaled to tract (Corresponds to Amber's
#' PWS_dat %>% rename(pop_bg_pws = SUM_POP_BG_PWS))
pws_reweighted <-
  bg_pws_dedup |> ## Exact duplicate rows already dropped (see bg_pws_dedup above)
  group_by(GEOID, PWSID) |>
  summarise(
    overlap_area = sum(overlap_area),
    value = first(value),
    block_group_area = first(block_group_area),
    .groups = "drop"
  ) |>
  mutate(
    tract_geoid = substr(GEOID, 1, 11),
    wgt = overlap_area / block_group_area
  ) |>
  group_by(GEOID) |>
  mutate(
    wgt_sum = sum(wgt),
    wgt_normalized = if_else(wgt_sum > 1, wgt / wgt_sum, wgt)
  ) |>
  ungroup() |>
  mutate(bg_wgt_pop = value * wgt_normalized) |>
  summarise(
    bg_wgt_pop = sum(bg_wgt_pop),
    total_unwgt_pop = sum(value),
    .by = c(tract_geoid, PWSID)
  ) |>
  left_join(
    tbl(con, us_tract_pws_tbl) |>
      select(
        GEOID,
        PWSID,
        PWS_Name,
        tract_area = !!sym(tract_area_col),
        epa_water_v3_5070_area,
        overlap_area
      ) |>
      distinct(), #' Drops problem tract PWSID pairs in IA, FL, VA
    by = c('tract_geoid' = 'GEOID', 'PWSID')
  ) |>
  filter(
    bg_wgt_pop != 0
  ) |>
  collect()


## =======================================================================
# Population Summaries -----
## =======================================================================
#' Using re-weighted population calculated in the last step (pws_reweighted),
#'     summarise on tract. Corresponds to an estimate of the total tract population served
#'      by each PWS (?).
#' Corresponds to Amber's {ct_pop_pws}
pws_tract_pop <-
  pws_reweighted |>
  summarise(
    n_pws = n(),
    ct_pop_pws = sum(bg_wgt_pop),
    .by = c(tract_geoid)
  )

#' Corresponds to the total population we estimate is served by a pws
pws_system_pop <-
  pws_reweighted |>
  summarise(
    n_tracts = n(),
    pws_total_pop = sum(bg_wgt_pop),
    .by = c(PWSID)
  )

## =======================================================================
# Joins | Population Estimates, Contaminants, Reweighting -----
## =======================================================================

pws_populations <-
  pws_reweighted |>
  left_join(pws_tract_pop, by = join_by(tract_geoid)) |>
  left_join(ct_pop_joe, by = join_by('tract_geoid' == 'GEOID')) |>
  left_join(pws_system_pop, by = join_by('PWSID')) |>
  mutate(
    pws_ct_total_prop = round(bg_wgt_pop / tract_total_pop, 2),
    pws_ct_pwsarea_prop = round(bg_wgt_pop / ct_pop_pws, 2)
  )

## =======================================================================
# Tract-Level Weighting -----
## =======================================================================
#' Weight contaminants by each PWS's share of the tract population,
#' then aggregate to tract.
#'
#'
chemical_rt_names <- c(
  'dcpa',
  'perchlorate',
  'dichloroethane',
  'dioxane',
  'HCFC',
  'Halon',
  'pf',
  'chlorate',
  'chrom',
  'cobalt',
  'molybdenum',
  'strontium',
  'vanadium',
  'fts',
  'lithium',
  'haa',
  'butanol',
  'germanium',
  'manganese'
)

pws_tract_contam <-
  pws_populations |>
  left_join(ucmr_combo_dat, by = join_by(PWSID)) |>
  mutate(
    wgt_flag = if_else(n_pws > 1, 1, 0),
    population_weight = bg_wgt_pop / ct_pop_pws
  ) |>
  group_by(tract_geoid, wgt_flag) |>
  mutate(
    pop_weight_sum = sum(population_weight, na.rm = TRUE),
    population_weight = if_else(
      pop_weight_sum > 1,
      population_weight / pop_weight_sum,
      population_weight
    )
  ) |>
  ungroup()

pws_tract_contam <-
  pws_tract_contam |>
  mutate(across(
    starts_with(chemical_rt_names),
    .fns = ~ .x * population_weight,
    .names = "{.col}_weighted"
  )) |>
  select(-contains('_detectpws_weighted'))

## =======================================================================
# Finish up tract exposure data
## =======================================================================

tictoc::tic()
tract_any_detect <-
  pws_tract_contam |>
  select(tract_geoid, contains(c('_detect'))) |>
  arrange(tract_geoid) |>
  distinct() |>
  group_by(tract_geoid) %>%
  summarise(across(
    ends_with("_detectpws"),
    ~ case_when(
      all(is.na(.)) ~ NA_real_,
      any(. == 1, na.rm = TRUE) ~ 1,
      TRUE ~ 0
    )
  )) |>
  ungroup()
tictoc::toc()


contam_tract_level <-
  pws_tract_contam |>
  group_by(tract_geoid) |>
  summarise(
    across(
      ends_with("_weighted"),
      ~ if_else(all(is.na(.x)), NA_real_, round(sum(.x, na.rm = TRUE), 9)),
      .names = "{.col}"
    ),
    .groups = "drop"
  ) |>
  left_join(ct_pop_joe, by = join_by(tract_geoid == GEOID)) |>
  left_join(pws_tract_pop, by = join_by(tract_geoid)) |>
  left_join(tract_any_detect, by = join_by(tract_geoid)) |>
  mutate(
    pws_coverage_proportion = round(ct_pop_pws / tract_total_pop, 3)
  ) |>
  rename(
    n_pws_ucmr = n_pws
  )

#' Capture how many systems we'll exclude with coverage flag threshold
#' The number of people we estimate in a tract divided by the total
#' number of people in a tract

#' Excludes 6,243 tracts out of 67,102
contam_tract_level |>
  filter(
    pws_coverage_proportion <= .1
  ) |>
  nrow()

#' Now we want to exclude those tracts and a column for the leftover
#' proportion of population served by, theoretically, some private water
#' system

contam_tract_level <-
  contam_tract_level |>
  mutate(
    prop_no_pws = 1 - pws_coverage_proportion
  )


## =======================================================================
# PWS-Level Weighting -----
## =======================================================================
#' Weight by each tract's share of the PWS's total served population,
#' then aggregate to PWS. Note: since contaminant values are constant
#' per PWS, this recovers the original values. Useful when rolling up
#' tract-level variables to the system level.

pws_contam <-
  pws_populations |>
  left_join(ucmr_combo_dat, by = join_by(PWSID)) |>
  mutate(
    population_weight = bg_wgt_pop / pws_total_pop
  ) |>
  group_by(PWSID) |>
  mutate(
    pop_weight_sum = sum(population_weight, na.rm = TRUE),
    population_weight = if_else(
      pop_weight_sum > 1,
      population_weight / pop_weight_sum,
      population_weight
    )
  ) |>
  ungroup()

pws_contam <-
  pws_contam |>
  mutate(across(
    starts_with(chemical_rt_names),
    .fns = ~ .x * population_weight,
    .names = "{.col}_weighted"
  )) |>
  select(-contains('_detectpws_weighted'))


## =======================================================================
# Finish up water system exposure data
## =======================================================================

#' Roll up proportion of tract population served by water system flag
#'   Does a water system serve at least X% of population??

contig_pop_served <-
  tbl(con, 'epa_water_v3_5070') |>
  select(PWSID, Population_Served_Count) |>
  collect()

ak_pop_served <-
  tbl(con, 'ak_epa_water_v3_3338') |>
  select(PWSID, Population_Served_Count) |>
  collect()


hi_pop_served <-
  tbl(con, 'hi_epa_water_v3_3759') |>
  select(PWSID, Population_Served_Count) |>
  collect()

water_sys_pop_served <-
  rbind(
    contig_pop_served,
    ak_pop_served,
    hi_pop_served
  ) |>
  distinct() #' Duplicate PWSIDs (see bg_pws_dedup) would otherwise repeat rows in the PWS-level output

#' Should now be one row per water system
stopifnot(!anyDuplicated(water_sys_pop_served$PWSID))

pws_coverage <-
  pws_populations |>
  summarise(
    served_pop = sum(bg_wgt_pop), # population interpolation captured
    .by = PWSID
  ) |>
  left_join(water_sys_pop_served, by = "PWSID") |>
  mutate(
    capture_rate = served_pop / Population_Served_Count,
    inclusion_flag = if_else(capture_rate >= 0.1, "yes", "no"),
    #' Systems reporting 0 population served give Inf. Set to missing after the
    #' flag (Inf >= 0.1 stays "yes"): an "Inf" in the CSV makes SAS read the column as text.
    capture_rate = if_else(is.infinite(capture_rate), NA_real_, capture_rate)
  )


#' Add dectection flags back to the finished data
pws_detect_flags <-
  ucmr_combo_dat |>
  select(PWSID, contains(c('detectpws')))


contam_pws_level <-
  pws_contam |>
  group_by(PWSID) |>
  summarise(
    across(
      ends_with("_weighted"),
      ~ round(sum(.x, na.rm = TRUE), 9),
      .names = "{.col}_sum"
    ),
    .groups = "drop"
  ) |>
  left_join(pws_coverage, by = join_by(PWSID)) |>
  left_join(pws_detect_flags, by = join_by(PWSID))

#' Capture the number of systems that will be excluded by the population
#' served flag

## =======================================================================
# write wide data for further uses ----
## =======================================================================

#' Write local | file names carry the vintage suffix ("" for 2010, "_tr2000" for 2000)
#' na = "": missing values as blanks, not "NA". SAS proc import reads a column
#' with "NA" in it as text, so every contaminant column became character in SAS.
tract_out_file <- str_glue('weighted_tract_level_ucmr_contam_wide{out_sfx}.csv')
pws_out_file <- str_glue('weighted_pws_level_ucmr_contam_wide{out_sfx}.csv')

write_csv(
  contam_tract_level,
  here::here('data', 'results', tract_out_file),
  na = ""
)

write_csv(
  contam_pws_level,
  here::here('data', 'results', pws_out_file),
  na = ""
)

#' Write to AC One Drive
#' Off for 2000 until results are reviewed (write_shared_outputs in _config.R)

if (write_shared_outputs) {
  write_csv(
    contam_pws_level,
    file.path(shared_dir, pws_out_file),
    na = ""
  )

  write_csv(
    contam_tract_level,
    file.path(shared_dir, tract_out_file),
    na = ""
  )
} else {
  cli::cli_alert_info(
    'Skipping OneDrive writes for {census_vintage} (write_shared_outputs = FALSE)'
  )
}
