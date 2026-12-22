#' PURPOSE:
#'   Hand check of the tract weighting in 03, for the 2000 build and 2010 v2.
#'   Takes a few tracts per build and recalculates their results from the raw
#'   inputs: census shapes and populations, water system shapes, and the UCMR
#'   values. Uses sf and plain arithmetic, none of 03's code or 02's overlaps.
#'
#'     Section 1  pick tracts: the simple case and the ones likely to go wrong
#'     Section 2  recalculate each tract, print the working, compare with 03's CSV
#'     Section 3  all tracts: how much do systems with no contaminant value
#'                pull the tract averages down?
#'
#'   Run after 03 has been run for both vintages. Read-only. Stops with an error
#'   at the end if a recalculated tract doesn't match. Section 3 only reports:
#'   it's about a method choice, not whether the code does what it says.
#'
#' THE CALCULATION, for one tract:
#'   1. Share of each block group's area inside each UCMR system. If a block
#'      group's shares add up to more than 1 (overlapping systems), scale to 1.
#'   2. People served by a system = block group population x share, added up
#'      over the tract's block groups.
#'   3. System weight = people served by it / people served by any UCMR system.
#'   4. Tract value = sum of (system's UCMR value x system weight). Systems with
#'      no value add nothing but keep their weight, as in 03 (see Section 3).
#'
#' LIMITS:
#'   Contiguous US tracts only. Candidate tracts are picked using 02's overlap
#'   table, but their numbers are not used in the recalculation.
#' ==========================================================================

library(tidyverse)
library(duckdb)
library(sf)

#' shared_dir and the coverage cutoff; both vintages are checked whatever
#' CENSUS_VINTAGE is. Set COVERAGE_CUTOFF = "70" first to check the 70% files.
source(here::here('code', 'weight_contam_flow', '_config.R'))

builds <- list(
  `2000` = list(
    vint = '00',
    db = here::here('data', 'tract00_water_system_db.duckdb'),
    csv = here::here('data', 'results', paste0('weighted_tract_level_ucmr_contam_wide_tr2000_cut', coverage_cutoff_pct, '.csv'))
  ),
  `2010 v2` = list(
    vint = '10',
    db = here::here('data', 'tract_water_system_db_v2.duckdb'),
    csv = here::here('data', 'results', paste0('weighted_tract_level_ucmr_contam_wide_v2_cut', coverage_cutoff_pct, '.csv'))
  )
)

tracts_per_type <- 2
seed <- 2026

#' Contaminant shown in the printed working (all of them are compared)
show_contam <- 'pfoa_3_medpws'

#' Relative difference allowed: overlap areas from sf and DuckDB differ slightly
tol <- 1e-6

#' A system with identical repeated rows in the water tables (issue #7)
dup_pwsid <- 'VA5019052'

ucmr <- haven::read_sas(file.path(shared_dir, 'ucmrcombined_pwscoded.sas7bdat'))
stopifnot(!anyDuplicated(ucmr$PWSID))

## =======================================================================
# Helpers ----
## =======================================================================

#' `sql` must return the shape as binary: unhex(geom_wkb) AS wkb. Much faster
#' than having R parse the hex text. `near`: keep only shapes whose bounding box
#' touches one of these shapes' boxes, before the slow st_make_valid().
read_shapes <- function(con, sql, near = NULL) {
  dat <- dbGetQuery(con, sql)
  geom <- st_as_sfc(structure(dat$wkb, class = 'WKB'), crs = 5070)
  shapes <- st_sf(select(as_tibble(dat), -wkb), geometry = geom)
  if (!is.null(near)) {
    boxes <- \(g) vapply(st_geometry(g), \(x) as.numeric(st_bbox(x)), numeric(4))
    a <- boxes(shapes)
    n <- boxes(near)
    touches <- map_lgl(seq_len(ncol(a)), \(i) any(
      a[1, i] <= n[3, ] & a[3, i] >= n[1, ] & a[2, i] <= n[4, ] & a[4, i] >= n[2, ]
    ))
    shapes <- shapes[coalesce(touches, FALSE), ]
  }
  st_make_valid(shapes)
}

#' TRUE where two numbers agree; both missing counts as agreeing.
#' `digits`: 03 rounds some columns, so allow half of the last digit as well.
agrees <- function(hand, output, digits) {
  both_na <- is.na(hand) & is.na(output)
  close <- abs(hand - output) <= tol * abs(hand) + 0.5001 * 10^-digits
  both_na | coalesce(close, FALSE)
}

## =======================================================================
# 1. Pick tracts ----
## =======================================================================

#' People served per tract x system, from 02's table. Used to pick tracts and
#' in Section 3, never in the recalculation.
stored_pairs <- function(con, vint) {
  dbGetQuery(con, str_glue(
    "SELECT DISTINCT GEOID, PWSID, value, overlap_area,
            block{vint}_group_5070_area AS bg_area
     FROM weighting.us_bg{vint}_group_pws_v3"
  )) |>
    as_tibble() |>
    filter(PWSID %in% ucmr$PWSID) |>
    summarise(share = sum(overlap_area) / first(bg_area), value = first(value),
              .by = c(GEOID, PWSID)) |>
    mutate(raw_sum = sum(share), .by = GEOID) |>
    mutate(tract_geoid = str_sub(GEOID, 1, 11)) |>
    summarise(people = sum(value * share / pmax(raw_sum, 1)), max_raw_sum = max(raw_sum),
              .by = c(tract_geoid, PWSID)) |>
    filter(people > 0)
}

pick_tracts <- function(pairs, out) {
  info <- pairs |>
    left_join(select(ucmr, PWSID, x = all_of(show_contam)), by = 'PWSID') |>
    summarise(
      n_sys = n(),
      max_raw_sum = max(max_raw_sum),
      no_value = sum(people[is.na(x)]) / sum(people),
      has_dup = any(PWSID == dup_pwsid),
      .by = tract_geoid
    ) |>
    inner_join(select(out, tract_geoid, coverage = pws_coverage_proportion), by = 'tract_geoid') |>
    filter(!str_sub(tract_geoid, 1, 2) %in% c('02', '15'), coverage >= .5)

  types <- list(
    'one system' = filter(info, n_sys == 1),
    'overlapping systems' = filter(info, n_sys >= 3, max_raw_sum > 1.1),
    'some systems have no value' = filter(info, no_value > .2, no_value < .8),
    'partly covered' = filter(info, n_sys >= 2, coverage < .8),
    'duplicated system' = filter(info, has_dup),
    'Delaware' = filter(info, str_starts(tract_geoid, '10'), n_sys >= 2)
  )

  set.seed(seed)
  imap(types, \(d, type) {
    if (!nrow(d)) stop("No tract found for type: ", type, call. = FALSE)
    slice_sample(arrange(d, tract_geoid), n = tracts_per_type) |> transmute(type = type, tract_geoid)
  }) |>
    list_rbind() |>
    distinct(tract_geoid, .keep_all = TRUE)
}

## =======================================================================
# 2. Recalculate a tract ----
## =======================================================================

#' bg: the tract's block groups; ws: UCMR water system shapes near the picked tracts
hand_tract <- function(bg, ws, tract_pop) {
  near <- ws[lengths(st_intersects(ws, bg)) > 0, ]
  people <- matrix(0, nrow(bg), nrow(near), dimnames = list(bg$GEOID, near$PWSID))

  for (b in seq_len(nrow(bg))) {
    shares <- numeric(nrow(near))
    for (w in seq_len(nrow(near))) {
      overlap <- st_intersection(st_geometry(bg)[b], st_geometry(near)[w])
      shares[w] <- sum(as.numeric(st_area(overlap))) / as.numeric(st_area(bg[b, ]))
    }
    if (sum(shares) > 1) shares <- shares / sum(shares)
    people[b, ] <- bg$value[b] * shares
  }

  served <- colSums(people)
  served <- served[served > 0]
  weight <- served / sum(served)
  values <- ucmr[match(names(served), ucmr$PWSID), ]

  list(
    systems = tibble(PWSID = names(served), people = served, weight = weight,
                     ucmr_value = values[[show_contam]]),
    n_sys = length(served),
    served = sum(served),
    coverage = sum(served) / tract_pop,
    contam = \(cols) map_dbl(cols, \(cn) {
      x <- values[[cn]]
      has <- !is.na(x)
      if (!any(has) || sum(served[has]) / tract_pop < coverage_cutoff) return(NA_real_)
      sum((x * served)[has]) / sum(served[has])
    })
  )
}

check_build <- function(b, label) {
  cli::cli_h1('{label}')
  if (!all(file.exists(b$db, b$csv))) stop(label, ": run 02 and 03 first.", call. = FALSE)

  con <- dbConnect(duckdb(), b$db, read_only = TRUE)
  on.exit(dbDisconnect(con, shutdown = TRUE))

  out <- read_csv(b$csv, col_types = cols(tract_geoid = col_character()),
                  guess_max = Inf, show_col_types = FALSE)
  weighted_cols <- str_subset(names(out), '_weighted$')
  source_cols <- str_remove(weighted_cols, '_weighted$')
  stopifnot(length(weighted_cols) > 0, all(source_cols %in% names(ucmr)))

  pairs <- stored_pairs(con, b$vint)
  picks <- pick_tracts(pairs, out)
  in_picks <- paste0("'", picks$tract_geoid, "'", collapse = ', ')

  bgs <- read_shapes(con, str_glue(
    "SELECT GEOID, value, unhex(geom_wkb) AS wkb FROM block{b$vint}_group_5070
     WHERE substr(GEOID, 1, 11) IN ({in_picks})"
  ))
  tract_pops <- dbGetQuery(con, str_glue(
    "SELECT GEOID, value FROM tract{b$vint}_5070 WHERE GEOID IN ({in_picks})"
  ))

  #' One shape per system: repeated rows are merged, so they can't count twice
  duckdb_register(con, 'ucmr_ids', distinct(ucmr, PWSID))
  ws <- read_shapes(con, "SELECT PWSID, unhex(geom_wkb) AS wkb FROM epa_water_v3_5070 SEMI JOIN ucmr_ids USING (PWSID)",
                    near = bgs)
  is_dup <- ws$PWSID %in% ws$PWSID[duplicated(ws$PWSID)]
  merged <- ws[is_dup, ] |> group_by(PWSID) |> summarise(.groups = 'drop')
  ws <- rbind(ws[!is_dup, ], merged)

  results <- pmap(picks, \(type, tract_geoid) {
    id <- tract_geoid
    bg <- bgs[str_sub(bgs$GEOID, 1, 11) == id, ]
    tract_pop <- tract_pops$value[tract_pops$GEOID == id]
    h <- hand_tract(bg, ws, tract_pop)
    o <- filter(out, .data$tract_geoid == id)
    stopifnot(nrow(o) == 1)

    cmp <- tibble(
      measure = c('n_pws_ucmr', 'tract_total_pop', 'ct_pop_pws', 'pws_coverage_proportion', weighted_cols),
      hand = c(h$n_sys, tract_pop, h$served, h$coverage, h$contam(source_cols)),
      digits = c(9, 9, 9, 3, rep(9, length(weighted_cols)))
    ) |>
      mutate(
        output = map_dbl(measure, \(m) as.numeric(o[[m]])),
        ok = agrees(hand, output, digits),
        build = label, type = type, tract_geoid = id
      )

    cli::cli_h2('{id}: {type}')
    print(as.data.frame(mutate(h$systems, people = round(people, 1), weight = round(weight, 4))), row.names = FALSE)
    shown <- filter(cmp, measure %in% c('ct_pop_pws', 'pws_coverage_proportion', paste0(show_contam, '_weighted')))
    print(as.data.frame(select(shown, measure, hand, output)), row.names = FALSE, digits = 8)
    if (all(cmp$ok)) cli::cli_alert_success('all {nrow(cmp)} measures match')
    else cli::cli_alert_danger('{sum(!cmp$ok)} of {nrow(cmp)} measures differ')
    cmp
  }) |>
    list_rbind()

  list(results = results, missing = missing_effect(pairs, out, weighted_cols, label))
}

## =======================================================================
# 3. Systems with no contaminant value ----
## =======================================================================
#' How many tracts the December 2026 fix affected. 03 used to divide by everyone
#' served by a UCMR system, so a system with no value counted as 0: with half the
#' served people on such a system, the tract average was half what the systems
#' with data show. 03 now divides by people on systems with a value. "lowered"
#' below is how far the old average was pulled down.
missing_effect <- function(pairs, out, weighted_cols, label) {
  kept <- out |> filter(n_ucmr_estimates > 0) |> select(tract_geoid)
  p <- semi_join(pairs, kept, by = 'tract_geoid')
  med_cols <- str_remove(str_subset(weighted_cols, '_medpws_weighted$'), '_weighted$')

  map(med_cols, \(cn) {
    p |>
      mutate(has = !is.na(ucmr[[cn]][match(PWSID, ucmr$PWSID)])) |>
      summarise(with_value = sum(people[has]) / sum(people), n_has = sum(has), n = n(), .by = tract_geoid) |>
      filter(n_has > 0) |>
      summarise(
        build = label,
        contaminant = cn,
        tracts_with_value = n(),
        partly_missing = sum(n_has < n),
        pct_partly_missing = round(100 * mean(n_has < n), 1),
        lowered_over_10pct = sum(with_value < .9),
        lowered_over_half = sum(with_value < .5)
      )
  }) |>
    list_rbind()
}

## =======================================================================
# Run and summarise ----
## =======================================================================

checked <- imap(builds, check_build)

cli::cli_h1('Systems with no contaminant value (tracts with an estimate at the {coverage_cutoff_pct}% cutoff)')
map(checked, 'missing') |>
  list_rbind() |>
  as.data.frame() |>
  print(row.names = FALSE)

cli::cli_h1('Summary')
results <- map(checked, 'results') |> list_rbind()
results |>
  summarise(measures = n(), differ = sum(!ok), .by = c(build, type, tract_geoid)) |>
  as.data.frame() |>
  print(row.names = FALSE)

bad <- filter(results, !ok)
if (nrow(bad)) {
  print(as.data.frame(select(bad, build, type, tract_geoid, measure, hand, output)), row.names = FALSE, digits = 10)
  stop(nrow(bad), " recalculated value(s) don't match 03's output; see above.", call. = FALSE)
}
cli::cli_alert_success('Every recalculated tract matches 03\'s output')
