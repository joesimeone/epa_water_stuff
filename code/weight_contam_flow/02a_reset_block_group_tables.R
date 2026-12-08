#' PURPOSE:
#'   One-off prep for the issue #8 fix: drop the block group x water system
#'   tables so 02_intersect_census_pws.R rebuilds them from the tract
#'   intersections. Tract tables are kept, so the slow tract intersections
#'   don't re-run.
#'
#'   2010: first copies the delivered (v1) DuckDB to the v2 file in _config.R,
#'   if the copy doesn't exist yet (~5.5 GB). The v1 file is never opened for
#'   writing. Close any R session that has either DB open before running this.
#'
#' RUN ORDER (per vintage):
#'   Sys.setenv(CENSUS_VINTAGE = "2000")   # or "2010"
#'   02a_reset_block_group_tables.R  ->  02_intersect_census_pws.R  ->  03 ...
#'
#'   Safe to re-run: it just drops the (fixed) block group tables again and 02
#'   rebuilds them the same way.
#' ==========================================================================

library(tidyverse)
library(duckdb)

source(here::here('code', 'weight_contam_flow', '_config.R'))

db_file <- here::here(db_path)
v1_file <- here::here(db_path_2010_v1)

#' Never touch the delivered 2010 DB
if (normalizePath(db_file, mustWork = FALSE) == normalizePath(v1_file, mustWork = FALSE)) {
  stop("db_path points at the delivered 2010 (v1) DB. Check _config.R.", call. = FALSE)
}


## =======================================================================
# 1. 2010: make the v2 copy ----
## =======================================================================

if (census_vintage == "2010" && !file.exists(db_file)) {
  if (!file.exists(v1_file)) {
    stop("Can't find the 2010 v1 DB to copy: ", v1_file, call. = FALSE)
  }

  #' A .wal file means a connection is open or wasn't closed cleanly; copying
  #' then could miss changes. Close / reopen-and-close the DB in R first.
  if (file.exists(paste0(v1_file, ".wal"))) {
    stop("Found ", basename(v1_file), ".wal: close every R session using it, then retry.", call. = FALSE)
  }

  cli::cli_alert("Copying {db_path_2010_v1} -> {db_path} (~{round(file.size(v1_file) / 1e9, 1)} GB)")

  ok <- file.copy(v1_file, db_file, overwrite = FALSE)
  stopifnot(ok, file.size(db_file) == file.size(v1_file))

  cli::cli_alert_success("Copied")
}

if (!file.exists(db_file)) {
  stop("DB not found: ", db_file, call. = FALSE)
}


## =======================================================================
# 2. Drop the block group tables ----
## =======================================================================

con <- dbConnect(duckdb(), db_file)

bg_tables <- c(
  str_glue('block{vint}_group_pws_v3_5070'),
  str_glue('ak_block{vint}_group_pws_v3_3338'),
  str_glue('hi_block{vint}_group_pws_v3_3759'),
  str_glue('block{vint}_group_pws_v3_ntnc_5070'),
  str_glue('ak_block{vint}_group_pws_v3_ntnc_3338'),
  str_glue('hi_block{vint}_group_pws_v3_ntnc_3759')
)

weighting_bg_tables <- c(
  str_glue('weighting.us_bg{vint}_group_pws_v3'),
  str_glue('weighting.us_bg{vint}_group_ntnc_v3')
)

#' Row counts before dropping, to compare with what 02 rebuilds
for (tbl in c(bg_tables, weighting_bg_tables)) {
  n <- tryCatch(
    dbGetQuery(con, str_glue("SELECT count(*) AS n FROM {tbl}"))$n,
    error = \(e) NA
  )
  cli::cli_alert_info("{tbl}: {if (is.na(n)) 'not found' else format(n, big.mark = ',')} rows before reset")
}

walk(c(bg_tables, weighting_bg_tables), \(tbl) {
  dbExecute(con, str_glue('DROP TABLE IF EXISTS {tbl};'))
})

#' Tract tables stay
stopifnot(!any(bg_tables %in% dbListTables(con)))
stopifnot(str_glue('tract{vint}_pws_v3_5070') %in% dbListTables(con))

dbDisconnect(con, shutdown = TRUE)

cli::cli_alert_success("Block group tables dropped from {db_path}. Next: 02_intersect_census_pws.R")
