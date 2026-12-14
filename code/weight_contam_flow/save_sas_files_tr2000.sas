/* ==========================================================================
   2000 census tract vintage | SAS export of the weighted tract contaminants

   Run AFTER 03_add_population_weights.R with CENSUS_VINTAGE = 2000 and after
   reviewing checks/check_tr2000_build.R. Mirrors the tract piece of
   save_sas_files.sas, with _tr2000 names so the 2010 datasets aren't touched.
   ========================================================================== */

proc import
    datafile = "C:\git\epa_water_stuff\data\results\weighted_tract_level_ucmr_contam_wide_tr2000.csv"
    out = work.ucmr_contam_tr2000
    dbms = csv
    replace;
    guessingrows = max;
run;

/* proc import reads tract_geoid as a number, dropping leading zeros
   (e.g. Alabama 01...). Pad back to an 11-character string. */
data ucmr_contam_tr2000;
    set ucmr_contam_tr2000;
    geoid_c = put(tract_geoid, z11.);
    drop tract_geoid;
    rename geoid_c = tract_geoid;
run;

proc contents data = work.ucmr_contam_tr2000; run;

/* Point a libref to the destination folder */
libname outlib "C:/Users/js5466/Drexel University/De Roos,Anneclaire - UCMR_CodedData-PWS_ForMDAC";

/* Same >= 50% coverage filter as the 2010 dataset.
   SAS dataset names max out at 32 characters: the 2010 name
   (weighted_tract_level_ucmr_contam) is exactly 32, so adding _tr2000 to it
   errors out. Shortened name keeps the _tr2000 suffix. */
data outlib.wtd_tract_ucmr_contam_tr2000;
    set work.ucmr_contam_tr2000;
    where pws_coverage_proportion >= .5;
run;

libname outlib clear;


/* ==========================================================================
   Covariate-joined analytic file (05_combine_covars.R, CENSUS_VINTAGE = 2000)
   Already filtered to coverage >= 0.5 by 05. 2010 equivalent:
   outlib.ucmr_tract_exposure_covariates. Name shortened to fit 32 characters.
   ========================================================================== */

proc import
    datafile = "C:\git\epa_water_stuff\data\results\ucmr_tract_exposure_covariates_tr2000.csv"
    out = work.ucmr_tract_fin_tr2000
    dbms = csv
    replace;
    guessingrows = max;
run;

/* County and state FIPS come in as numbers too (01001 -> 1001). Pad them
   back to text the same way; leave a missing value blank. */
data ucmr_tract_fin_tr2000;
    set ucmr_tract_fin_tr2000;
    length co_geoid_c $5 statefp_c $2;
    geoid_c = put(tract_geoid, z11.);
    if not missing(co_geoid) then co_geoid_c = put(co_geoid, z5.);
    if not missing(statefp00) then statefp_c = put(statefp00, z2.);
    drop tract_geoid co_geoid statefp00;
    rename geoid_c = tract_geoid co_geoid_c = co_geoid statefp_c = statefp00;
run;

proc contents data = work.ucmr_tract_fin_tr2000; run;

libname outlib "C:/Users/js5466/Drexel University/De Roos,Anneclaire - UCMR_CodedData-PWS_ForMDAC";

data outlib.ucmr_tract_exp_covars_tr2000;
    set work.ucmr_tract_fin_tr2000;
run;

libname outlib clear;
