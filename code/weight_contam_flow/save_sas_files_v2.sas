/* ==========================================================================
   2010 census tracts | v2 (bug fixes #7, #8, Weld County smoking) | SAS export

   Run AFTER, with CENSUS_VINTAGE = 2010:
     03_add_population_weights.R, derive_tract_weighted_syr_estimates.R,
     clean_smoking_prevalence_estimates.R, 05_combine_covars.R
   and after reviewing checks/check_2010_v2.R.

   Writes next to the v1 datasets in the shared folder; v1 is not touched.
   SAS names max out at 32 characters, and v1's
   weighted_tract_level_ucmr_contam is exactly 32, so v2 uses short names
   (same pattern as the _tr2000 datasets):

     v1                                 v2
     weighted_tract_level_ucmr_contam   wtd_tract_ucmr_contam_v2
     weighted_pws_level_ucmr_contam     wtd_pws_ucmr_contam_v2
     ucmr_tract_exposure_covariates     ucmr_tract_exp_covars_v2

   See documentation/v2_changes.md.
   ========================================================================== */

proc import
    datafile = "C:\git\epa_water_stuff\data\results\weighted_tract_level_ucmr_contam_wide_v2.csv"
    out = work.ucmr_contam_v2
    dbms = csv
    replace;
    guessingrows = max;
run;

proc import
    datafile = "C:\git\epa_water_stuff\data\results\weighted_pws_level_ucmr_contam_wide_v2.csv"
    out = work.ucmr_pws_contam_v2
    dbms = csv
    replace;
    guessingrows = max;
run;

proc import
    datafile = "C:\git\epa_water_stuff\data\results\ucmr_tract_exposure_covariates_v2.csv"
    out = work.ucmr_tract_fin_v2
    dbms = csv
    replace;
    guessingrows = max;
run;

/* proc import reads tract_geoid as a number, dropping leading zeros
   (e.g. Alabama 01...). Pad back to an 11-character string. */
data ucmr_contam_v2;
    set ucmr_contam_v2;
    geoid_c = put(tract_geoid, z11.);
    drop tract_geoid;
    rename geoid_c = tract_geoid;
run;

/* County and state FIPS come in as numbers too (01001 -> 1001). Pad them
   back to text the same way; leave a missing value blank. */
data ucmr_tract_fin_v2;
    set ucmr_tract_fin_v2;
    length co_geoid_c $5 statefp_c $2;
    geoid_c = put(tract_geoid, z11.);
    if not missing(co_geoid) then co_geoid_c = put(co_geoid, z5.);
    if not missing(statefp10) then statefp_c = put(statefp10, z2.);
    drop tract_geoid co_geoid statefp10;
    rename geoid_c = tract_geoid co_geoid_c = co_geoid statefp_c = statefp10;
run;

proc contents data = work.ucmr_contam_v2; run;
proc contents data = work.ucmr_pws_contam_v2; run;
proc contents data = work.ucmr_tract_fin_v2; run;

/* Point a libref to the destination folder */
libname outlib "C:/Users/js5466/Drexel University/De Roos,Anneclaire - UCMR_CodedData-PWS_ForMDAC";

/* Same >= 50% coverage filter as v1 */
data outlib.wtd_tract_ucmr_contam_v2;
    set work.ucmr_contam_v2;
    where pws_coverage_proportion >= .5;
run;

data outlib.wtd_pws_ucmr_contam_v2;
    set work.ucmr_pws_contam_v2;
run;

/* Already filtered to coverage >= 0.5 by 05 */
data outlib.ucmr_tract_exp_covars_v2;
    set work.ucmr_tract_fin_v2;
run;

libname outlib clear;
