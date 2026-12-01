#' PURPOSE:
#'   One place to say which census vintage the weighting pipeline runs on.
#'   Every script in code/weight_contam_flow sources this file, so table
#'   names, the DuckDB file, and output file names all follow from one setting.
#'
#' HOW TO USE:
#'   !! On the tract2000 branch the default is 2000, so scripts run the 2000
#'   !! build without any setup. FLIP BACK TO "2010" BEFORE MERGING INTO MAIN.
#'
#'   To run the original 2010 build instead, set the environment variable
#'   before sourcing any script:
#'
#'     Sys.setenv(CENSUS_VINTAGE = "2010")
#'
#' WHAT IT DEFINES:
#'   census_vintage       "2000" or "2010"
#'   vint                 two-digit suffix used in table / column names ("00" / "10")
#'   db_path              DuckDB file for this vintage
#'   db_path_2010         the original 2010 DuckDB (source of water system tables)
#'   out_sfx              suffix for result files ("" for 2010, "_tr2000" for 2000)
#'   covariate_dir        root folder for covariate CSVs read by 05
#'   write_shared_outputs whether scripts may write to Anneclaire's OneDrive.
#'                        FALSE for 2000 until results are reviewed.
#' ==========================================================================

census_vintage <- Sys.getenv("CENSUS_VINTAGE", unset = "2000") # TODO: back to "2010" before merging

if (!census_vintage %in% c("2000", "2010")) {
  stop(
    "CENSUS_VINTAGE must be '2000' or '2010', not '",
    census_vintage,
    "'"
  )
}

vint <- substr(census_vintage, 3, 4)

#' The 2010 DB keeps its original name so nothing about the 2010 build moves.
#' The 2000 build gets its own file: a leftover hardcoded 2010 table name then
#' fails loudly ("table not found") instead of silently mixing vintages.
db_path_2010 <- "data/tract_water_system_db.duckdb"

db_path <-
  if (census_vintage == "2010") {
    db_path_2010
  } else {
    stringr::str_glue("data/tract{vint}_water_system_db.duckdb")
  }

out_sfx <- if (census_vintage == "2010") "" else stringr::str_glue("_tr{census_vintage}")

#' Covariate CSVs. 05 reads every CSV under this folder, and data/ is shared
#' between the main checkout and the tract2000 worktree, so 2000 covariates get
#' their own root. Otherwise the 2010 run of 05 would pick them up too.
covariate_dir <-
  if (census_vintage == "2010") {
    "data/covariates"
  } else {
    stringr::str_glue("data/covariates_tr{census_vintage}")
  }

#' Keep 2000 results local until they've been reviewed
write_shared_outputs <- census_vintage == "2010"

#' Shared OneDrive folder for deliverables
shared_dir <-
  "C:/Users/js5466/Drexel University/De Roos,Anneclaire - UCMR_CodedData-PWS_ForMDAC"

cli::cli_alert_info(
  "Census vintage {census_vintage} | DuckDB: {db_path} | output suffix: '{out_sfx}'"
)
