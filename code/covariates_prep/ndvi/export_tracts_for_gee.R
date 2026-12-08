#' PURPOSE: Write tract boundaries as zipped shapefiles for upload to Google
#' Earth Engine as table assets, for the NDVI extraction.
#'
#'   1. All 2000 build tracts (tract00_national.parquet: the 2000 cartographic
#'      boundary tracts, CONUS + AK + HI) -> gee_tract00_national.zip
#'      Used by gee_tract00_ndvi_2008_watermask.js.
#'   2. A handful of 2010 test tracts (tract10_national.parquet, the same 2010
#'      cartographic boundary source as the original NDVI asset)
#'      -> gee_tract10_watermask_test.zip
#'      Used by gee_check_watermask_2010.js to confirm the water-mask step
#'      reproduces the delivered 2010 NDVI.
#'
#' Both carry GISJOIN built the same way as the original 2010 asset:
#'   "G" + state FIPS + "0" + county FIPS + "0" + tract code
#' Output: data/covariates_tr2000/ndvi/gee_upload/ (data/ is gitignored)
#' ==========================================================================

library(tidyverse)
library(sf)

source(here::here('code', 'weight_contam_flow', '_config.R'))

census_dir <- here::here('data', 'source_data', 'census_boundaries', 'tracts')
out_dir <- here::here('data', 'covariates_tr2000', 'ndvi', 'gee_upload')
fs::dir_create(out_dir)

#' 2010 test tracts: water-heavy and all-land tracts in DE and the FL Keys,
#' with their delivered (water-masked) NDVI in gee_check_watermask_2010.js
test_gisjoin_10 <- c(
  'G1000010990000', # 10001990000, 100% water
  'G1000050990000', # 10005990000, 100% water
  'G1000030990100', # 10003990100, 100% water
  'G1000010040501', # 10001040501, all land
  'G1000010040100', # 10001040100, all land
  'G1200870972500', # 12087972500, 96% water
  'G1200870971800', # 12087971800, 92% water
  'G1200870972300' # 12087972300, all land
)

add_gisjoin <- function(dat) {
  dat |>
    mutate(
      GISJOIN = str_c(
        'G',
        substr(GEOID, 1, 2),
        '0',
        substr(GEOID, 3, 5),
        '0',
        substr(GEOID, 6, 11)
      )
    ) |>
    select(GISJOIN, GEOID)
}

#' Write one zipped shapefile (GEE needs .shp / .shx / .dbf / .prj together)
write_gee_zip <- function(dat, name) {
  tmp <- file.path(tempdir(), name)
  fs::dir_create(tmp)
  shp <- file.path(tmp, str_glue('{name}.shp'))

  dat |>
    st_transform(4326) |>
    st_make_valid() |>
    st_write(shp, delete_dsn = file.exists(shp), quiet = TRUE)

  zip_path <- file.path(out_dir, str_glue('{name}.zip'))
  if (file.exists(zip_path)) file.remove(zip_path)
  utils::zip(
    zip_path,
    files = list.files(tmp, full.names = TRUE),
    flags = '-j9X'
  )
  cli::cli_alert_success('{nrow(dat)} tracts -> {zip_path}')
}


## =======================================================================
# 1. 2000 build tracts ----
## =======================================================================

tract00 <-
  sfarrow::st_read_parquet(file.path(census_dir, 'tract00_national.parquet')) |>
  add_gisjoin()

stopifnot(!anyDuplicated(tract00$GISJOIN), all(nchar(tract00$GISJOIN) == 14))

#' 121 tracts have empty geometry in the 2000 cartographic boundary files (all
#' zero population). Empty shapes can break a GEE table upload and would get no
#' NDVI anyway, so leave them out.
empty00 <- st_is_empty(tract00)
cli::cli_alert_info('Dropping {sum(empty00)} tracts with empty geometry')
tract00 <- tract00[!empty00, ]

write_gee_zip(tract00, 'gee_tract00_national')


## =======================================================================
# 2. 2010 test tracts ----
## =======================================================================

tract10_test <-
  sfarrow::st_read_parquet(file.path(census_dir, 'tract10_national.parquet')) |>
  add_gisjoin() |>
  filter(GISJOIN %in% test_gisjoin_10)

stopifnot(nrow(tract10_test) == length(test_gisjoin_10))

write_gee_zip(tract10_test, 'gee_tract10_watermask_test')
