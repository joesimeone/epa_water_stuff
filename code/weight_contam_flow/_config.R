#' PURPOSE:
#'   One place to say which census vintage the weighting pipeline runs on.
#'   Every script in code/weight_contam_flow sources this file, so table
#'   names, the DuckDB file, and output file names all follow from one setting.
#'
#' HOW TO USE:
#'   The default is 2010 (v2). To run the 2000 build instead, set the
#'   environment variable before sourcing any script (once per R session):
#'
#'     Sys.setenv(CENSUS_VINTAGE = "2000")
#'
#'   Tract estimates also have a coverage cutoff, 50 (default) or 70. Each
#'   cutoff is its own dataset, so run 03, the arsenic / TTHM script and 05 once
#'   per cutoff:
#'
#'     Sys.setenv(COVERAGE_CUTOFF = "70")
#'
#' 2010 v1 vs v2:
#'   The delivered 2010 dataset (v1) has bugs #7, #8 and the Weld County smoking
#'   gap. The code here always builds v2 (the fixed version) for 2010: its own
#'   DuckDB copy and "_v2" file names, so no v1 file is ever overwritten. v1
#'   is the preserved files plus main's code at the time of delivery. See
#'   documentation/v2_changes.md.
#'
#' WHAT IT DEFINES:
#'   census_vintage       "2000" or "2010"
#'   vint                 two-digit suffix used in table / column names ("00" / "10")
#'   db_path              DuckDB file this run reads and writes
#'   db_path_2010_v1      the delivered 2010 DuckDB. Never written: source of the
#'                        2010 v2 copy and of the water system tables for 2000
#'   out_sfx              suffix for result files ("_v2" for 2010, "_tr2000" for 2000)
#'   coverage_cutoff      smallest share of a tract's people that must be on systems
#'                        with a value for a contaminant, or its estimate is
#'                        missing (0.5 or 0.7). See _average_to_tract.R
#'   tract_sfx            out_sfx plus the cutoff ("_v2_cut50", "_tr2000_cut70"), for
#'                        files that depend on it. The water system files don't
#'   covariate_dir        root folder for covariate CSVs read by 05
#'   covariate_files      the exact CSVs 05 joins, relative to covariate_dir,
#'                        in join (and column) order
#'   write_shared_outputs whether scripts may write to Anneclaire's OneDrive.
#'                        FALSE for both until results are reviewed.
#' ==========================================================================

census_vintage <- Sys.getenv("CENSUS_VINTAGE", unset = "2010") # set "2000" for the _tr2000 build

if (!census_vintage %in% c("2000", "2010")) {
  stop(
    "CENSUS_VINTAGE must be '2000' or '2010', not '",
    census_vintage,
    "'"
  )
}

vint <- substr(census_vintage, 3, 4)

#' The delivered 2010 DB keeps its name and is only ever opened read-only.
#' 2010 v2 runs on a copy (made by 02a_reset_block_group_tables.R).
#' The 2000 build has its own file: a leftover hardcoded 2010 table name then
#' fails loudly ("table not found") instead of silently mixing vintages.
db_path_2010_v1 <- "data/tract_water_system_db.duckdb"

db_path <-
  if (census_vintage == "2010") {
    "data/tract_water_system_db_v2.duckdb"
  } else {
    stringr::str_glue("data/tract{vint}_water_system_db.duckdb")
  }

out_sfx <- if (census_vintage == "2010") "_v2" else stringr::str_glue("_tr{census_vintage}")

#' Coverage cutoff for tract estimates, in percent
coverage_cutoff_pct <- Sys.getenv("COVERAGE_CUTOFF", unset = "50")

if (!coverage_cutoff_pct %in% c("50", "70")) {
  stop("COVERAGE_CUTOFF must be '50' or '70', not '", coverage_cutoff_pct, "'")
}

coverage_cutoff <- as.numeric(coverage_cutoff_pct) / 100
tract_sfx <- paste0(out_sfx, "_cut", coverage_cutoff_pct)

#' Covariate CSVs. data/ is shared between the main checkout and the tract2000
#' worktree, so 2000 covariates get their own root.
covariate_dir <-
  if (census_vintage == "2010") {
    "data/covariates"
  } else {
    stringr::str_glue("data/covariates_tr{census_vintage}")
  }

#' 05 joins exactly these files, in this order (which sets the column order).
#' Arsenic / TTHM has one file per cutoff. For 2010, arsenic / TTHM and smoking
#' are the _v2 files (#7 / #8 and the Weld County fix); the v1 files sit next to
#' them and are never read.
covariate_files <-
  if (census_vintage == "2010") {
    c(
      "acs5_2010/acs_2010_covariates.csv",
      paste0("epa_6yr_review/weighted_tract_level_syr6_contam_wide", tract_sfx, ".csv"),
      "mlrc_land_cover/tract10_tree_canopy_08.csv",
      "nvdi/tract2010_L5L7C2L2_NDVI_mean_median_max_2008_watermask (1).csv",
      "pm25_downscaler/pm25_2008_tract10.csv",
      "smoking_prevalence/clean_county_smoking_estimates_v2.csv"
    )
  } else {
    c(
      "acs5_2009/acs_2009_covariates_tr2000.csv",
      paste0("epa_6yr_review/weighted_tract_level_syr6_contam_wide", tract_sfx, ".csv"),
      "mlrc_land_cover/tract00_tree_canopy_08.csv",
      "ndvi/tract2000_L5L7C2L2_NDVI_mean_median_max_2008_watermask.csv",
      "pm25_downscaler/pm25_2008_tract00.csv",
      "smoking_prevalence/clean_county_smoking_estimates_tr2000.csv"
    )
  }

#' Keep results local until they've been reviewed (2010 v2 and 2000)
write_shared_outputs <- FALSE

#' Shared OneDrive folder for deliverables
shared_dir <-
  "C:/Users/js5466/Drexel University/De Roos,Anneclaire - UCMR_CodedData-PWS_ForMDAC"

cli::cli_alert_info(
  "Census vintage {census_vintage} | DuckDB: {db_path} | output suffix: '{out_sfx}' | tract cutoff: {coverage_cutoff_pct}% ('{tract_sfx}')"
)
