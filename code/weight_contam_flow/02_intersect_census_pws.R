# Imports ----------------------------------------------------------------
library(sf)
library(tidyverse)
library(duckdb)

source(here::here('code', 'weight_contam_flow', '_config.R'))

#' Table names carry the census vintage via {vint} ("10" / "00"), set in _config.R.
#' Water system tables (epa_water_v3_*, ntnc_v3_*) have no vintage in their names:
#' for 2000 they're copies of the 2010 tables (01d_copy_water_tables.R).


## ===========================================================================
# Database Pre-reqs  ----
## ===========================================================================

con <- dbConnect(
  duckdb(),
  db_path
)


dbExecute(con, "LOAD spatial;")

dbListTables(con)

## =======================================================================
# Intersection Function -----
## =======================================================================

generate_itws_query <- function(tbl_name, lhs_geom, rhs_geom) {
  intersect_query <-
    str_glue(
      "
CREATE TABLE {tbl_name} AS

WITH
  bg_spatial AS (
    SELECT *, ST_MakeValid(ST_GeomFromHEXWKB(geom_wkb)) AS geom
    FROM {lhs_geom}
  ),
  ws_spatial AS (
    SELECT *, ST_MakeValid(ST_GeomFromHEXWKB(geom_wkb)) AS geom
    FROM {rhs_geom}
  )

SELECT
  bg.* EXCLUDE (geom_wkb, geom),
  ws.* EXCLUDE (geom_wkb, geom),
  ST_Area(bg.geom) AS {lhs_geom}_area,
  ST_Area(ws.geom) AS {rhs_geom}_area,
  ST_Area(ST_Intersection(bg.geom, ws.geom)) AS overlap_area,
 ST_AsHEXWKB(ST_Intersection(bg.geom, ws.geom)) AS geom_wkb
 FROM bg_spatial bg
JOIN ws_spatial ws
  ON ST_Intersects(bg.geom, ws.geom)"
    )

  return(intersect_query)
}


#' Block group x water system intersections (issue #8).
#'
#' DuckDB plans generate_itws_query()'s JOIN ... ON ST_Intersects as its R-tree
#' SPATIAL_JOIN operator, which silently drops some real intersections (~1% of
#' block group pairs in 2000, ~2% in 2010). Block groups nest exactly in tracts,
#' so instead: for every (tract, PWSID) pair in the tract intersection table,
#' test only the block groups in that tract, with a plain hash join and
#' ST_Intersects as a filter. No SPATIAL_JOIN, and it can't miss a pair the
#' tract table has. The tract table must exist first.
#'
#' Same output columns, in the same order, as generate_itws_query().
#' NOTE: keep the `pairs` CTE with renamed geometry columns. Writing this as a
#' single SELECT with bg.* / ws.* and three joins trips an internal DuckDB
#' binder error ("Failed to bind column reference PWSID").
generate_bg_from_tract_query <- function(tbl_name, lhs_geom, rhs_geom, tract_itws_tbl) {
  str_glue(
    "
CREATE TABLE {tbl_name} AS

WITH
  candidates AS (
    SELECT DISTINCT GEOID AS cand_tract, PWSID AS cand_pwsid
    FROM {tract_itws_tbl}
  ),
  bg_spatial AS (
    SELECT * EXCLUDE (geom_wkb), ST_MakeValid(ST_GeomFromHEXWKB(geom_wkb)) AS bg_geom
    FROM {lhs_geom}
  ),
  ws_spatial AS (
    SELECT * EXCLUDE (geom_wkb), ST_MakeValid(ST_GeomFromHEXWKB(geom_wkb)) AS ws_geom
    FROM {rhs_geom}
  ),
  pairs AS (
    SELECT bg.*, ws.*
    FROM candidates c
    JOIN bg_spatial bg ON substr(bg.GEOID, 1, 11) = c.cand_tract
    JOIN ws_spatial ws ON ws.PWSID = c.cand_pwsid
  )

SELECT
  * EXCLUDE (bg_geom, ws_geom),
  ST_Area(bg_geom) AS {lhs_geom}_area,
  ST_Area(ws_geom) AS {rhs_geom}_area,
  ST_Area(ST_Intersection(bg_geom, ws_geom)) AS overlap_area,
  ST_AsHEXWKB(ST_Intersection(bg_geom, ws_geom)) AS geom_wkb
FROM pairs
WHERE ST_Intersects(bg_geom, ws_geom)"
  )
}


# Generate Sql strings for intersections  --------------------------------

## V3 Queries (Contiguous US)
tract_pws_5070_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('tract{vint}_pws_v3_5070'),
    lhs_geom = str_glue('tract{vint}_5070'),
    rhs_geom = 'epa_water_v3_5070'
  )

block_group_pws_5070_v3_query <-
  generate_bg_from_tract_query(
    tbl_name = str_glue('block{vint}_group_pws_v3_5070'),
    lhs_geom = str_glue('block{vint}_group_5070'),
    rhs_geom = 'epa_water_v3_5070',
    tract_itws_tbl = str_glue('tract{vint}_pws_v3_5070')
  )

## V3 Queries (Hawaii & Alaska)
ak_tract_pws_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('ak_tract{vint}_pws_v3_3338'),
    lhs_geom = str_glue('ak_tract{vint}_3338'),
    rhs_geom = 'ak_epa_water_v3_3338'
  )

ak_bg_pws_v3_query <-
  generate_bg_from_tract_query(
    tbl_name = str_glue('ak_block{vint}_group_pws_v3_3338'),
    lhs_geom = str_glue('ak_block{vint}_group_3338'),
    rhs_geom = 'ak_epa_water_v3_3338',
    tract_itws_tbl = str_glue('ak_tract{vint}_pws_v3_3338')
  )

hi_tract_pws_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('hi_tract{vint}_pws_v3_3759'),
    lhs_geom = str_glue('hi_tract{vint}_3759'),
    rhs_geom = 'hi_epa_water_v3_3759'
  )

hi_bg_pws_v3_query <-
  generate_bg_from_tract_query(
    tbl_name = str_glue('hi_block{vint}_group_pws_v3_3759'),
    lhs_geom = str_glue('hi_block{vint}_group_3759'),
    rhs_geom = 'hi_epa_water_v3_3759',
    tract_itws_tbl = str_glue('hi_tract{vint}_pws_v3_3759')
  )


## =======================================================================
# Adding NTNCs to the fray ----
## =======================================================================
## V3 Queries (Contiguous US)
tract_ntnc_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('tract{vint}_pws_v3_ntnc_5070'),
    lhs_geom = str_glue('tract{vint}_5070'),
    rhs_geom = 'ntnc_v3_5070'
  )

block_group_ntnc_v3_query <-
  generate_bg_from_tract_query(
    tbl_name = str_glue('block{vint}_group_pws_v3_ntnc_5070'),
    lhs_geom = str_glue('block{vint}_group_5070'),
    rhs_geom = 'ntnc_v3_5070',
    tract_itws_tbl = str_glue('tract{vint}_pws_v3_ntnc_5070')
  )

ak_tract_ntnc_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('ak_tract{vint}_pws_v3_ntnc_3338'),
    lhs_geom = str_glue('ak_tract{vint}_3338'),
    rhs_geom = 'ak_ntnc_v3_3338'
  )

ak_block_group_ntnc_v3_query <-
  generate_bg_from_tract_query(
    tbl_name = str_glue('ak_block{vint}_group_pws_v3_ntnc_3338'),
    lhs_geom = str_glue('ak_block{vint}_group_3338'),
    rhs_geom = 'ak_ntnc_v3_3338',
    tract_itws_tbl = str_glue('ak_tract{vint}_pws_v3_ntnc_3338')
  )

hi_tract_ntnc_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('hi_tract{vint}_pws_v3_ntnc_3759'),
    lhs_geom = str_glue('hi_tract{vint}_3759'),
    rhs_geom = 'hi_ntnc_v3_3759'
  )

hi_block_group_ntnc_v3_query <-
  generate_bg_from_tract_query(
    tbl_name = str_glue('hi_block{vint}_group_pws_v3_ntnc_3759'),
    lhs_geom = str_glue('hi_block{vint}_group_3759'),
    rhs_geom = 'hi_ntnc_v3_3759',
    tract_itws_tbl = str_glue('hi_tract{vint}_pws_v3_ntnc_3759')
  )


# Execute Queries  -------------------------------------------------------

#' Each table is built only if it doesn't exist yet, so a re-run after dropping
#' the block group tables (02a_reset_block_group_tables.R) rebuilds just those
#' and reuses the slow tract intersections. Order matters: every tract table
#' comes before the block group tables that use it as their candidate list.
intersection_queries <-
  list(
    # Contiguous US
    tract_pws_5070_v3_query,
    tract_ntnc_v3_query,
    block_group_pws_5070_v3_query,
    block_group_ntnc_v3_query,
    # Alaska & Hawaii
    ak_tract_pws_v3_query,
    hi_tract_pws_v3_query,
    ak_tract_ntnc_v3_query,
    hi_tract_ntnc_v3_query,
    ak_bg_pws_v3_query,
    hi_bg_pws_v3_query,
    ak_block_group_ntnc_v3_query,
    hi_block_group_ntnc_v3_query
  )

#' Table name from "CREATE TABLE <name> AS"
query_table_name <- function(query) {
  str_match(query, "CREATE TABLE (\\S+) AS")[, 2]
}

built_tables <- character()

for (query in intersection_queries) {
  tbl <- query_table_name(query)

  if (dbExistsTable(con, tbl)) {
    cli::cli_alert_info('{tbl} already written')
  } else {
    cli::cli_alert('Building {tbl}')
    dbExecute(con, query)
    built_tables <- c(built_tables, tbl)
  }
}

## =================================================================================
# Combine contiguous US w HI & AK ----
## =================================================================================
#' To simplify things and because we don't technically need the geometries anymore,
#' we're going to bind contiguous US data w/ Ak & HI. We'll do this for the intersected
#' tables for now.
#'
#' UNION ALL is positional, so the area columns keep the contiguous-US names
#' (e.g. block{vint}_group_5070_area) for AK & HI rows too.

dbExecute(con, "CREATE SCHEMA IF NOT EXISTS weighting;")

#' Combined tables: (contiguous US, Alaska, Hawaii) source tables, in that order.
#' A combined table is (re)built if it's missing or if any of its sources was
#' just rebuilt above, so it can never hold stale block group rows.
combined_tables <-
  list(
    us_tract_pws_v3 = c(
      str_glue('tract{vint}_pws_v3_5070'),
      str_glue('ak_tract{vint}_pws_v3_3338'),
      str_glue('hi_tract{vint}_pws_v3_3759')
    ),
    us_bg_group_pws_v3 = c(
      str_glue('block{vint}_group_pws_v3_5070'),
      str_glue('ak_block{vint}_group_pws_v3_3338'),
      str_glue('hi_block{vint}_group_pws_v3_3759')
    ),
    us_tract_ntnc_v3 = c(
      str_glue('tract{vint}_pws_v3_ntnc_5070'),
      str_glue('ak_tract{vint}_pws_v3_ntnc_3338'),
      str_glue('hi_tract{vint}_pws_v3_ntnc_3759')
    ),
    us_bg_group_ntnc_v3 = c(
      str_glue('block{vint}_group_pws_v3_ntnc_5070'),
      str_glue('ak_block{vint}_group_pws_v3_ntnc_3338'),
      str_glue('hi_block{vint}_group_pws_v3_ntnc_3759')
    )
  )

#' Combined table names carry the vintage: us_tract{vint}_pws_v3, us_bg{vint}_group_pws_v3, ...
names(combined_tables) <-
  names(combined_tables) |>
  str_replace('^us_tract', str_glue('us_tract{vint}')) |>
  str_replace('^us_bg', str_glue('us_bg{vint}'))

## List tables is schema agnostic
existing <- dbListTables(con)

iwalk(combined_tables, \(sources, combined) {
  stale <- any(sources %in% built_tables)

  if (combined %in% existing && !stale) {
    cli::cli_alert_success('weighting.{combined} already written')
    return(invisible())
  }

  if (stale) {
    cli::cli_alert('Rebuilding weighting.{combined}: a source table was rebuilt')
  }

  dbExecute(con, str_glue('DROP TABLE IF EXISTS weighting.{combined};'))
  dbExecute(
    con,
    str_glue(
      "CREATE TABLE weighting.{combined} AS
SELECT * EXCLUDE (geom_wkb) FROM {sources[1]}
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM {sources[2]}
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM {sources[3]}"
    )
  )
})


dbDisconnect(con)
