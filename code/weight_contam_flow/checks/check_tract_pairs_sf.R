#' PURPOSE:
#'   Issue #8 follow-up: are the TRACT x water system intersection tables
#'   complete? The #8 fix builds block group pairs from the tract tables, and
#'   those were built with the same DuckDB SPATIAL_JOIN that dropped block group
#'   pairs. This recomputes tract x community water system pairs for a few
#'   states with an independent implementation (sf / GEOS) and compares.
#'
#'   Contiguous US (5070) community water systems only: these are the tables
#'   the UCMR weights use. Run before 02a / 02.
#'
#'   Read-only: opens the DBs read-only and writes nothing. Close any R session
#'   that has them open first.
#'
#' READING THE OUTPUT:
#'   missing_in_db  pairs sf finds that the DB table doesn't have. Pairs with
#'                  overlap_area ~0 only touch at a boundary (GEOS and DuckDB
#'                  can disagree on those); real misses have real area.
#'   extra_in_db    pairs in the DB that sf doesn't find (expected 0).
#' ==========================================================================

library(tidyverse)
library(duckdb)
library(sf)

Sys.setenv(CENSUS_VINTAGE = "2000")
source(here::here('code', 'weight_contam_flow', '_config.R'))

#' States to check: Mississippi (the Picayune case from #8), Texas, California
check_states <- c('28', '48', '06')

#' Tract tables are the same in the 2010 v1 and v2 DBs (02a never touches them)
dbs <- list(
  `2000` = list(path = here::here(db_path), vint = '00'),
  `2010` = list(path = here::here(db_path_2010_v1), vint = '10')
)

wkb_to_sf <- function(dat, id_col) {
  out <- st_sf(geometry = st_as_sfc(structure(dat$geom_wkb, class = 'WKB'), crs = 5070))
  out[[id_col]] <- dat[[id_col]]
  st_make_valid(out)
}

check_tract_pairs <- function(con, st, vint, ws) {
  tr <-
    dbGetQuery(
      con,
      str_glue("SELECT GEOID, geom_wkb FROM tract{vint}_5070 WHERE substr(GEOID, 1, 2) = '{st}'")
    ) |>
    wkb_to_sf('GEOID')

  #' Water systems near the state (bbox prefilter), then exact intersects
  ws_near <- ws[st_intersects(ws, st_as_sfc(st_bbox(tr)), sparse = FALSE)[, 1], ]

  hits <- st_intersects(tr, ws_near)

  sf_pairs <-
    tibble(
      GEOID = rep(tr$GEOID, lengths(hits)),
      PWSID = ws_near$PWSID[unlist(hits)]
    ) |>
    distinct()

  db_pairs <-
    dbGetQuery(
      con,
      str_glue(
        "SELECT DISTINCT GEOID, PWSID FROM tract{vint}_pws_v3_5070 WHERE substr(GEOID, 1, 2) = '{st}'"
      )
    ) |>
    as_tibble()

  missing <- anti_join(sf_pairs, db_pairs, by = join_by(GEOID, PWSID))
  extra <- anti_join(db_pairs, sf_pairs, by = join_by(GEOID, PWSID))

  #' Overlap area of each missing pair: real misses vs boundary touches
  if (nrow(missing) > 0) {
    missing$overlap_area <-
      map2_dbl(missing$GEOID, missing$PWSID, \(g, p) {
        a <- st_intersection(
          st_geometry(tr[tr$GEOID == g, ]),
          st_geometry(ws_near[ws_near$PWSID == p, ])
        )
        if (length(a) == 0) 0 else sum(as.numeric(st_area(a)))
      })
  } else {
    missing$overlap_area <- numeric()
  }

  list(
    summary = tibble(
      st_fips = st,
      tracts = nrow(tr),
      pairs_sf = nrow(sf_pairs),
      pairs_db = nrow(db_pairs),
      missing_in_db = nrow(missing),
      missing_area_gt_1m2 = sum(missing$overlap_area > 1),
      missing_area_m2 = sum(missing$overlap_area),
      extra_in_db = nrow(extra)
    ),
    missing = missing,
    extra = extra
  )
}

results <-
  imap(dbs, \(db, vintage) {
    cli::cli_h1('{vintage} tracts')

    con <- dbConnect(duckdb(), db$path, read_only = TRUE)
    on.exit(dbDisconnect(con, shutdown = TRUE))

    ws <-
      dbGetQuery(con, "SELECT PWSID, geom_wkb FROM epa_water_v3_5070") |>
      wkb_to_sf('PWSID')

    res <- map(check_states, \(st) {
      cli::cli_alert('State {st}')
      check_tract_pairs(con, st, db$vint, ws)
    })

    summary <- map(res, 'summary') |> list_rbind() |> mutate(vintage = vintage, .before = 1)
    print(summary, width = Inf)

    list(
      summary = summary,
      missing = map(res, 'missing') |> list_rbind(),
      extra = map(res, 'extra') |> list_rbind()
    )
  })

cli::cli_h1('All')
map(results, 'summary') |> list_rbind() |> print(width = Inf)

#' Real misses (overlap > 1 m2), largest first
map(results, \(r) filter(r$missing, overlap_area > 1)) |>
  list_rbind(names_to = 'vintage') |>
  arrange(desc(overlap_area)) |>
  print(n = 30)
