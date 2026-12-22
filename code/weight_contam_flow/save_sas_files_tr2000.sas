/* ==========================================================================
   2000 census tract vintage | SAS export, 50% and 70% coverage cutoffs

   Run AFTER, with CENSUS_VINTAGE = 2000 and once for each COVERAGE_CUTOFF
   (50, 70):
     03_add_population_weights.R, derive_tract_weighted_syr_estimates.R,
     05_combine_covars.R
   and after reviewing checks/check_cutoff_datasets.R.

   Writes (none of these replace the datasets from before the cutoffs,
   wtd_tract_ucmr_contam_tr2000 and ucmr_tract_exp_covars_tr2000):

     wtd_tract_ucmr_tr2000_cut50, _cut70      weighted contaminants
     ucmr_tract_covars_tr2000_cut50, _cut70   contaminants + covariates
     tract_ucmr_measured_tr2000               how much of each tract was measured

   SAS dataset names max out at 32 characters, so these are shortened.
   ========================================================================== */

%let results = C:\git\epa_water_stuff\data\results;

/* Point a libref to the destination folder */
libname outlib "C:/Users/js5466/Drexel University/De Roos,Anneclaire - UCMR_CodedData-PWS_ForMDAC";

%macro export_cutoff(cut);

    proc import
        datafile = "&results.\weighted_tract_level_ucmr_contam_wide_tr2000_cut&cut..csv"
        out = work.contam_&cut.
        dbms = csv
        replace;
        guessingrows = max;
    run;

    proc import
        datafile = "&results.\ucmr_tract_exposure_covariates_tr2000_cut&cut..csv"
        out = work.combined_&cut.
        dbms = csv
        replace;
        guessingrows = max;
    run;

    /* proc import reads tract_geoid as a number, dropping leading zeros
       (e.g. Alabama 01...). Pad back to an 11-character string.
       Keep tracts with at least one estimate left after the cutoff. */
    data outlib.wtd_tract_ucmr_tr2000_cut&cut.;
        set work.contam_&cut.;
        where n_ucmr_estimates > 0;
        geoid_c = put(tract_geoid, z11.);
        drop tract_geoid;
        rename geoid_c = tract_geoid;
    run;

    /* Already filtered the same way by 05. County and state FIPS come in as
       numbers too (01001 -> 1001). Pad them back to text the same way; leave a
       missing value blank. */
    data outlib.ucmr_tract_covars_tr2000_cut&cut.;
        set work.combined_&cut.;
        length co_geoid_c $5 statefp_c $2;
        geoid_c = put(tract_geoid, z11.);
        if not missing(co_geoid) then co_geoid_c = put(co_geoid, z5.);
        if not missing(statefp00) then statefp_c = put(statefp00, z2.);
        drop tract_geoid co_geoid statefp00;
        rename geoid_c = tract_geoid co_geoid_c = co_geoid statefp_c = statefp00;
    run;

    proc contents data = outlib.wtd_tract_ucmr_tr2000_cut&cut.; run;
    proc contents data = outlib.ucmr_tract_covars_tr2000_cut&cut.; run;

%mend export_cutoff;

%export_cutoff(50);
%export_cutoff(70);

/* Share of people, people and systems measured, per contaminant. Same for both
   cutoffs, and includes every tract (not only those kept above). */
proc import
    datafile = "&results.\tract_level_ucmr_measured_share_tr2000.csv"
    out = work.measured
    dbms = csv
    replace;
    guessingrows = max;
run;

data outlib.tract_ucmr_measured_tr2000;
    set work.measured;
    geoid_c = put(tract_geoid, z11.);
    drop tract_geoid;
    rename geoid_c = tract_geoid;
run;

proc contents data = outlib.tract_ucmr_measured_tr2000; run;

libname outlib clear;
