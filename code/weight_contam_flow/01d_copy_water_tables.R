#' PURPOSE:
#'   For any non-2010 vintage, copy the already-ingested EPA v3 water system
#'   tables (CWS + NTNC; contiguous US, AK, HI) out of the 2010 DuckDB and into
#'   this vintage's DuckDB.
#'
#'   Why copy instead of re-ingesting from the geopackage?
#'     1. Guarantees both vintages use byte-identical water system boundaries
#'        (same lwgeom repairs, same duplicate-PWSID st_union fix).
#'     2. Much faster than re-reading / validating the geopackage.
#'     3. The 2010 DB is attached READ_ONLY, so nothing in it can change.
#'
#'   Run after 01_ingest_shapefiles_duckdb.R / 01_ingest_AK_HI_duckdb.R and
#'   before 02_intersect_census_pws.R.
#'
#'   NOTE: DuckDB won't attach the 2010 file while another R session holds it
#'   open for writing. Close any 2010 connections first.
#' ==========================================================================

library(tidyverse)
library(duckdb)

source(here::here('code', 'weight_contam_flow', '_config.R'))

if (census_vintage == "2010") {
  stop("Nothing to copy: the 2010 DB is the source of these tables.")
}

con <- dbConnect(duckdb(), db_path)

dbExecute(con, "INSTALL spatial")
dbExecute(con, "LOAD spatial;")

dbExecute(
  con,
  str_glue("ATTACH '{db_path_2010_v1}' AS db10 (READ_ONLY);")
)

water_tables <- c(
  # Community water systems
  'epa_water_v3_5070',
  'ak_epa_water_v3_3338',
  'hi_epa_water_v3_3759',
  # Non-transient non-community systems
  'ntnc_v3_5070',
  'ak_ntnc_v3_3338',
  'hi_ntnc_v3_3759'
)

#' dbListTables() can list tables from attached catalogs too, so check this
#' vintage's own catalog explicitly
exists_in_this_db <- function(tbl_name) {
  dbGetQuery(
    con,
    str_glue(
      "SELECT COUNT(*) AS n FROM information_schema.tables
       WHERE table_catalog = current_database()
         AND table_schema = 'main'
         AND table_name = '{tbl_name}'"
    )
  )$n >
    0
}

walk(water_tables, \(tbl_name) {
  if (exists_in_this_db(tbl_name)) {
    cli::cli_alert('{tbl_name} already copied')
    return(invisible())
  }

  dbExecute(
    con,
    str_glue("CREATE TABLE {tbl_name} AS SELECT * FROM db10.main.{tbl_name};")
  )

  #' Row counts should match exactly
  n_new <- dbGetQuery(con, str_glue("SELECT COUNT(*) AS n FROM {tbl_name}"))$n
  n_old <- dbGetQuery(
    con,
    str_glue("SELECT COUNT(*) AS n FROM db10.main.{tbl_name}")
  )$n

  stopifnot(n_new == n_old)

  cli::cli_alert_success('{tbl_name}: {n_new} rows copied')
})

dbExecute(con, "DETACH db10;")

dbDisconnect(con)
