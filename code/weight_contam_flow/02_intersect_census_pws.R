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


# Generate Sql strings for intersections  --------------------------------

## V3 Queries (Contiguous US)
tract_pws_5070_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('tract{vint}_pws_v3_5070'),
    lhs_geom = str_glue('tract{vint}_5070'),
    rhs_geom = 'epa_water_v3_5070'
  )

block_group_pws_5070_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('block{vint}_group_pws_v3_5070'),
    lhs_geom = str_glue('block{vint}_group_5070'),
    rhs_geom = 'epa_water_v3_5070'
  )

## V3 Queries (Hawaii & Alaska)
ak_tract_pws_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('ak_tract{vint}_pws_v3_3338'),
    lhs_geom = str_glue('ak_tract{vint}_3338'),
    rhs_geom = 'ak_epa_water_v3_3338'
  )

ak_bg_pws_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('ak_block{vint}_group_pws_v3_3338'),
    lhs_geom = str_glue('ak_block{vint}_group_3338'),
    rhs_geom = 'ak_epa_water_v3_3338'
  )

hi_tract_pws_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('hi_tract{vint}_pws_v3_3759'),
    lhs_geom = str_glue('hi_tract{vint}_3759'),
    rhs_geom = 'hi_epa_water_v3_3759'
  )

hi_bg_pws_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('hi_block{vint}_group_pws_v3_3759'),
    lhs_geom = str_glue('hi_block{vint}_group_3759'),
    rhs_geom = 'hi_epa_water_v3_3759'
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
  generate_itws_query(
    tbl_name = str_glue('block{vint}_group_pws_v3_ntnc_5070'),
    lhs_geom = str_glue('block{vint}_group_5070'),
    rhs_geom = 'ntnc_v3_5070'
  )

ak_tract_ntnc_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('ak_tract{vint}_pws_v3_ntnc_3338'),
    lhs_geom = str_glue('ak_tract{vint}_3338'),
    rhs_geom = 'ak_ntnc_v3_3338'
  )

ak_block_group_ntnc_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('ak_block{vint}_group_pws_v3_ntnc_3338'),
    lhs_geom = str_glue('ak_block{vint}_group_3338'),
    rhs_geom = 'ak_ntnc_v3_3338'
  )

hi_tract_ntnc_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('hi_tract{vint}_pws_v3_ntnc_3759'),
    lhs_geom = str_glue('hi_tract{vint}_3759'),
    rhs_geom = 'hi_ntnc_v3_3759'
  )

hi_block_group_ntnc_v3_query <-
  generate_itws_query(
    tbl_name = str_glue('hi_block{vint}_group_pws_v3_ntnc_3759'),
    lhs_geom = str_glue('hi_block{vint}_group_3759'),
    rhs_geom = 'hi_ntnc_v3_3759'
  )


# Execute Queries  -------------------------------------------------------

## Contiguous US
if (
  !all(
    c(
      str_glue('block{vint}_group_pws_v3_5070'),
      str_glue('tract{vint}_pws_v3_5070'),
      str_glue('tract{vint}_pws_v3_ntnc_5070'),
      str_glue('block{vint}_group_pws_v3_ntnc_5070')
    ) %in%
      dbListTables(con)
  )
) {
  dbExecute(con, tract_pws_5070_v3_query)
  dbExecute(con, block_group_pws_5070_v3_query)
  dbExecute(con, tract_ntnc_v3_query)
  dbExecute(con, block_group_ntnc_v3_query)
} else {
  cli::cli_alert_info('v3 data already written')
}


## Hawaii & Alaska
non_contig_tables <-
  c(
    str_glue('ak_tract{vint}_pws_v3_3338'),
    str_glue('ak_block{vint}_group_pws_v3_3338'),
    str_glue('hi_tract{vint}_pws_v3_3759'),
    str_glue('hi_block{vint}_group_pws_v3_3759')
  )


## Hawaii & Alaska
if (!all(sapply(non_contig_tables, dbExistsTable, conn = con))) {
  dbExecute(con, ak_tract_pws_v3_query)
  dbExecute(con, hi_tract_pws_v3_query)
  dbExecute(con, ak_tract_ntnc_v3_query)
  dbExecute(con, hi_tract_ntnc_v3_query)
  dbExecute(con, ak_bg_pws_v3_query)
  dbExecute(con, hi_bg_pws_v3_query)
  dbExecute(con, ak_block_group_ntnc_v3_query)
  dbExecute(con, hi_block_group_ntnc_v3_query)
} else {
  cli::cli_alert_info('v3 data already written')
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

## List tables is schema agnostic
if (!c(str_glue('us_tract{vint}_pws_v3') %in% dbListTables(con))) {
  dbExecute(
    con,
    str_glue(
      "CREATE TABLE weighting.us_tract{vint}_pws_v3 AS
SELECT * EXCLUDE (geom_wkb) FROM tract{vint}_pws_v3_5070
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM ak_tract{vint}_pws_v3_3338
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM hi_tract{vint}_pws_v3_3759"
    )
  )
} else {
  cli::cli_alert_success('table already written')
}


if (!c(str_glue('us_bg{vint}_group_pws_v3') %in% dbListTables(con))) {
  dbExecute(
    con,
    str_glue(
      "CREATE TABLE weighting.us_bg{vint}_group_pws_v3 AS
SELECT * EXCLUDE (geom_wkb) FROM block{vint}_group_pws_v3_5070
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM ak_block{vint}_group_pws_v3_3338
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM hi_block{vint}_group_pws_v3_3759"
    )
  )
} else {
  cli::cli_alert_success('table already written')
}


if (!c(str_glue('us_tract{vint}_ntnc_v3') %in% dbListTables(con))) {
  dbExecute(
    con,
    str_glue(
      "CREATE TABLE weighting.us_tract{vint}_ntnc_v3 AS
SELECT * EXCLUDE (geom_wkb) FROM tract{vint}_pws_v3_ntnc_5070
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM ak_tract{vint}_pws_v3_ntnc_3338
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM hi_tract{vint}_pws_v3_ntnc_3759"
    )
  )
} else {
  cli::cli_alert_success('table already written')
}


if (!c(str_glue('us_bg{vint}_group_ntnc_v3') %in% dbListTables(con))) {
  dbExecute(
    con,
    str_glue(
      "CREATE TABLE weighting.us_bg{vint}_group_ntnc_v3 AS
SELECT * EXCLUDE (geom_wkb) FROM block{vint}_group_pws_v3_ntnc_5070
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM ak_block{vint}_group_pws_v3_ntnc_3338
UNION ALL
SELECT * EXCLUDE (geom_wkb) FROM hi_block{vint}_group_pws_v3_ntnc_3759"
    )
  )
} else {
  cli::cli_alert_success('table already written')
}


dbDisconnect(con)
