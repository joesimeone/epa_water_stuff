#' PURPOSE: Get tree canopy cover for
#' tracts in 2008. Comes from already processed
#' contiguous US data & alaska & hawaii datat
#' that I'm processing here
#'
#' Census vintage comes from code/weight_contam_flow/_config.R:
#'   2010: HEAT tract10_zonal_stats + AK / HI zonal stats on 2010 tracts
#'         -> data/covariates/mlrc_land_cover/tract10_tree_canopy_08.csv
#'   2000: HEAT tract00_zonal_stats + AK / HI zonal stats on 2000 tracts
#'         -> data/covariates_tr2000/mlrc_land_cover/tract00_tree_canopy_08.csv
#' Both are zonal means computed directly on that vintage's tract boundaries
#' (no crosswalk). The 2008 AK / HI rasters are the same for both vintages.
#' Output columns are the same for both, except the key is GEOID10 / GEOID00.
#' ========================================
library(arrow)
library(tidyverse)

source(here::here('code', 'weight_contam_flow', '_config.R'))

#' Tract ID column: HEAT zonal stats / tigris
key_col <- str_glue('GEOID{vint}')
tigris_id_col <- if (census_vintage == "2010") "GEOID10" else "CTIDFP00"


## ================================================
# Imports ----
## ================================================

#' 1. Contiguous tree canopy cover data for 2008
treecan_dir <- str_glue(
  '//files.drexel.edu/colleges/SOPH/Shared/UHC/Projects/Schinasi_HEAT/mrlc/data/tract{vint}_zonal_stats/tree_canopy'
)

treecan_ds <-
  open_dataset(treecan_dir) |>
  filter(year == 2008)


#' 3. AK & HI Rasters for zonal stats

## Zip Extension
zip_ext <- c('/vsizip')

## Directory
raster_path <-
  '//files.drexel.edu/colleges/SOPH/Shared/UHC/Projects/Schinasi_HEAT/mrlc/data/zipped_raster_files'


## Full File paths ------
ak_rast_path <-
  file.path(
    zip_ext,
    raster_path,
    'nlcd_tcc_SEAK_2008_v2023-5_wgs84.zip/nlcd_tcc_seak_wgs84_v2023-5_20080101_20081231.tif'
  )

hi_rast_path <-
  file.path(
    zip_ext,
    raster_path,
    'nlcd_tcc_HAWAII_2008_v2023-5_wgs84.zip/nlcd_tcc_hawaii_wgs84_v2023-5_20080101_20081231.tif'
  )

#' Pull in raster files | I'm just going to use default mrlc
#' and capture them in commented out code below
ak_rast <-
  terra::rast(ak_rast_path)

# sf::st_crs(ak_rast)
# Coordinate Reference System:
#   User input: Albers_Conical_Equal_Area
#   wkt:
# PROJCRS["Albers_Conical_Equal_Area",
#     BASEGEOGCRS["WGS 84",
#         DATUM["World Geodetic System 1984",
#             ELLIPSOID["WGS 84",6378137,298.257223563,
#                 LENGTHUNIT["metre",1]]],
#         PRIMEM["Greenwich",0,
#             ANGLEUNIT["degree",0.0174532925199433]],
#         ID["EPSG",4326]],
#     CONVERSION["Albers Equal Area",
#         METHOD["Albers Equal Area",
#             ID["EPSG",9822]],
#         PARAMETER["Latitude of false origin",50,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8821]],
#         PARAMETER["Longitude of false origin",-154,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8822]],
#         PARAMETER["Latitude of 1st standard parallel",55,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8823]],
#         PARAMETER["Latitude of 2nd standard parallel",65,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8824]],
#         PARAMETER["Easting at false origin",0,
#             LENGTHUNIT["metre",1],
#             ID["EPSG",8826]],
#         PARAMETER["Northing at false origin",0,
#             LENGTHUNIT["metre",1],
#             ID["EPSG",8827]]],
#     CS[Cartesian,2],
#         AXIS["easting",east,
#             ORDER[1],
#             LENGTHUNIT["metre",1,
#                 ID["EPSG",9001]]],
#         AXIS["northing",north,
#             ORDER[2],
#             LENGTHUNIT["metre",1,
#                 ID["EPSG",9001]]]]

hi_rast <-
  terra::rast(hi_rast_path)

#' sf::st_crs(hi_rast)
#' Coordinate Reference System:
#   User input: Albers_Conical_Equal_Area
#   wkt:
# PROJCRS["Albers_Conical_Equal_Area",
#     BASEGEOGCRS["WGS 84",
#         DATUM["World Geodetic System 1984",
#             ELLIPSOID["WGS 84",6378137,298.257223563,
#                 LENGTHUNIT["metre",1]]],
#         PRIMEM["Greenwich",0,
#             ANGLEUNIT["degree",0.0174532925199433]],
#         ID["EPSG",4326]],
#     CONVERSION["Albers Equal Area",
#         METHOD["Albers Equal Area",
#             ID["EPSG",9822]],
#         PARAMETER["Latitude of false origin",3,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8821]],
#         PARAMETER["Longitude of false origin",-157,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8822]],
#         PARAMETER["Latitude of 1st standard parallel",8,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8823]],
#         PARAMETER["Latitude of 2nd standard parallel",18,
#             ANGLEUNIT["degree",0.0174532925199433],
#             ID["EPSG",8824]],
#         PARAMETER["Easting at false origin",0,
#             LENGTHUNIT["metre",1],
#             ID["EPSG",8826]],
#         PARAMETER["Northing at false origin",0,
#             LENGTHUNIT["metre",1],
#             ID["EPSG",8827]]],
#     CS[Cartesian,2],
#         AXIS["easting",east,
#             ORDER[1],
#             LENGTHUNIT["metre",1,
#                 ID["EPSG",9001]]],
#         AXIS["northing",north,
#             ORDER[2],
#             LENGTHUNIT["metre",1,
#                 ID["EPSG",9001]]]]

#' 2. Alaska & HI tracts for zonal stats

hi_src_tracts <-
  tigris::tracts(state = 'HI', year = as.numeric(census_vintage))


ak_src_tracts <-
  tigris::tracts(state = 'AK', year = as.numeric(census_vintage))

## =======================================================================
# Zonal Stats Function -----
## =======================================================================

#' For each tract in Hawaii & Alaska, we want to calculate a mean
#' of the pixels that fall within a given tract boundary. This
#' function does that
derive_zonal_stats <-
  function(
    raster_dat,
    shp_dat,
    measure,
    year,
    mlrc_est_name
  ) {
    ## Re-project boundary file based on raster's projection | Filter for memory & iteration
    bounds_dat <-
      shp_dat |>
      dplyr::mutate(st_fips = substr(GEOID, 1, 2)) |>
      sf::st_transform(sf::st_crs(raster_dat))

    ## Zonal stats calculation with {exactextractr} || Output = Matrix
    cli::cli_alert('Deriving Zonal Stats for FIPS: {unique(shp_dat$st_fips)}')
    pixel_summary <- exactextractr::exact_extract(
      raster_dat,
      bounds_dat,
      'mean',
      progress = FALSE
    )

    ## Store zonal stats matrix in new variable | 1 Row of Matrix = 1 Row of Data
    bounds_dat[[mlrc_est_name]] <- pixel_summary

    ## Reformat data for eventual write to parquet file
    bounds_dat <-
      bounds_dat |>
      sf::st_drop_geometry() |>
      dplyr::mutate(year = year, metric = measure) |>
      dplyr::select(GEOID, st_fips, year, metric, {{ mlrc_est_name }}) |>
      dplyr::as_tibble()

    return(bounds_dat)
  }

## Derive tree canopy estimates

# Alaska (Only South East Alaska)
ak_tree_can <-
  ak_src_tracts |>
  rename(GEOID = !!sym(tigris_id_col)) |>
  derive_zonal_stats(
    raster_dat = ak_rast,
    measure = 'tree_canopy',
    year = 2008,
    mlrc_est_name = 'tree_can'
  )

# Hawaii
hi_tree_can <-
  hi_src_tracts |>
  rename(GEOID = !!sym(tigris_id_col)) |>
  derive_zonal_stats(
    raster_dat = hi_rast,
    measure = 'tree_canopy',
    year = 2008,
    mlrc_est_name = 'tree_can'
  )


## =======================================================================
# Combine with 2008 tree canopy data ----
## =======================================================================

hi_tree_can <-
  hi_tree_can |>
  rename(!!key_col := GEOID, measure = metric)

ak_tree_can <-
  ak_tree_can |>
  rename(!!key_col := GEOID, measure = metric)

#' Contiguous US. The tract00 zonal stats have geoid00 / tree_can / valid_frac /
#' year / st_fips (no measure column), so line them up with the 2010 columns:
#' GEOID00, tree_can, measure, year, st_fips. valid_frac (share of the tract with
#' valid pixels) is dropped to keep the 2010 layout.
treecan_conus <- treecan_ds |> collect()

if (census_vintage != "2010") {
  treecan_conus <-
    treecan_conus |>
    transmute(
      !!key_col := geoid00,
      tree_can,
      measure = 'tree_canopy',
      year,
      st_fips
    )
}

treecan_08 <-
  treecan_conus |>
  rbind(
    hi_tree_can,
    ak_tree_can
  )

stopifnot(!anyDuplicated(treecan_08[[key_col]]))

cli::cli_alert_info(
  '{nrow(treecan_conus)} CONUS + {nrow(hi_tree_can)} HI + {nrow(ak_tree_can)} AK tracts | tree_can missing: {sum(is.na(treecan_08$tree_can))}'
)


## =======================================================================
# Write ----
## =======================================================================

treecan_out_dir <- here::here(covariate_dir, 'mlrc_land_cover')
fs::dir_create(treecan_out_dir)

write_csv(
  treecan_08,
  file.path(treecan_out_dir, str_glue('tract{vint}_tree_canopy_08.csv'))
)
