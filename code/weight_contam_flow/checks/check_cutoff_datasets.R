#' PURPOSE:
#'   Check the four tract datasets the pipeline writes (2010 and 2000, at the 50%
#'   and 70% cutoffs) and the measured-share files. Stops if any test fails.
#'
#'   Compares them with:
#'     - the estimates from check_cutoffs_50_vs_70.R, which are calculated
#'       separately from the pipeline (run that first)
#'     - the files from before the fix (no _cut50 / _cut70 in the name)
#'
#'   Run after 03, derive_tract_weighted_syr_estimates.R and 05 for both builds and
#'   both cutoffs. Read-only.
#' ==========================================================================

library(tidyverse)

test_results <- read_rds(
  here::here('data', 'results', 'compare_methods', 'cutoff_comparison.rds')
)$results

builds <- tribble(
  ~build, ~sfx,      ~syr_dir,
  '2010', '_v2',     here::here('data', 'covariates', 'epa_6yr_review'),
  '2000', '_tr2000', here::here('data', 'covariates_tr2000', 'epa_6yr_review')
)
cutoffs <- c('50' = .5, '70' = .7)

#' Pre-fix water system files. 03 rewrites these, so the copy is the baseline.
backup_dir <- here::here('data', 'results', '_backup_before_cutoffs_2026-12-17')

read_tracts <- function(path) {
  read_csv(
    path,
    col_types = cols(tract_geoid = col_character()),
    guess_max = Inf,
    show_col_types = FALSE
  )
}

pass <- function(ok, msg) {
  if (!isTRUE(ok)) stop('FAILED: ', msg, call. = FALSE)
  cli::cli_alert_success(msg)
}

#' Same missing cells, and values within rounding
same_values <- function(a, b, tol = 1.5e-9) {
  a <- as.matrix(a)
  b <- as.matrix(b)
  all(dim(a) == dim(b)) && all(is.na(a) == is.na(b)) && max(abs(a - b), na.rm = TRUE) <= tol
}

same_table <- function(a, b) isTRUE(all.equal(a, b, check.attributes = FALSE))

counts <- pmap(builds, \(build, sfx, syr_dir) {
  results <- \(file) here::here('data', 'results', file)
  test <- test_results[[build]]
  old_tract <- read_tracts(results(str_glue('weighted_tract_level_ucmr_contam_wide{sfx}.csv')))
  old_final <- read_tracts(results(str_glue('ucmr_tract_exposure_covariates{sfx}.csv')))
  measured <- read_tracts(results(str_glue('tract_level_ucmr_measured_share{sfx}.csv')))
  measured_syr <- read_tracts(file.path(syr_dir, str_glue('tract_level_syr6_measured_share{sfx}.csv')))

  cli::cli_h1('{build} | measured-share files')

  test_row <- match(measured$tract_geoid, test$tracts$tract_geoid)
  contams <- str_subset(names(old_tract), '_weighted$') |> str_remove('_weighted$')
  syr_contams <- c('arsenic_fin_median', 'tthm_fin_median')

  pass(!anyDuplicated(measured$tract_geoid) && setequal(measured$tract_geoid, old_tract$tract_geoid),
       'One row per tract, same tracts as before')
  pass(
    same_values(measured[paste0(contams, '_share')], test$measured_share[test_row, contams], 1e-8) &&
      same_values(
        measured_syr[paste0(syr_contams, '_share')],
        test$measured_share[match(measured_syr$tract_geoid, test$tracts$tract_geoid), syr_contams], 1e-8
      ),
    'Every share matches the separate calculation'
  )
  pass(
    all(as.matrix(measured[paste0(contams, '_systems')]) ==
          measured$n_pws_ucmr - test$systems_missing[test_row, contams]),
    'Number of measured systems is right'
  )
  pass(max(nchar(names(measured))) <= 32, 'Column names fit the 32 character SAS limit')

  pws_file <- str_glue('weighted_pws_level_ucmr_contam_wide{sfx}.csv')
  read_pws <- \(path) read_csv(path, guess_max = Inf, show_col_types = FALSE) |> arrange(PWSID)
  pass(same_table(read_pws(results(pws_file)), read_pws(file.path(backup_dir, pws_file))),
       'Water system file is unchanged')

  imap(cutoffs, \(cutoff, pct) {
    cli::cli_h1('{build} | {pct}% cutoff')
    tract <- read_tracts(results(str_glue('weighted_tract_level_ucmr_contam_wide{sfx}_cut{pct}.csv')))
    syr <- read_tracts(file.path(syr_dir, str_glue('weighted_tract_level_syr6_contam_wide{sfx}_cut{pct}.csv')))
    final <- read_tracts(results(str_glue('ucmr_tract_exposure_covariates{sfx}_cut{pct}.csv')))

    expected <- test$new
    expected[is.na(test$measured_share) | test$measured_share < cutoff] <- NA

    pass(
      same_values(tract[paste0(contams, '_weighted')],
                  expected[match(tract$tract_geoid, test$tracts$tract_geoid), contams]),
      str_glue('All {length(contams)} UCMR estimates match the separate calculation')
    )
    pass(
      same_values(syr[paste0(syr_contams, '_weighted')],
                  expected[match(syr$tract_geoid, test$tracts$tract_geoid), syr_contams]),
      'Arsenic and TTHM match the separate calculation'
    )

    #' Everything except the estimates should be as it was before the fix
    other_cols <- names(old_tract) |> str_subset('_weighted$', negate = TRUE)
    in_order <- \(d, cols) d |> arrange(tract_geoid) |> select(all_of(cols))
    pass(same_table(in_order(tract, other_cols), in_order(old_tract, other_cols)),
         'Detect flags, population and coverage columns are unchanged')

    n_left <- rowSums(!is.na(final[str_subset(names(final), '_weighted$') |>
                                     str_subset('arsenic|tthm', negate = TRUE)]))
    pass(all(n_left > 0) && all(final$n_ucmr_estimates == n_left),
         'Every tract in the final file has at least one UCMR estimate')
    n_test <- test$tracts[[paste0('n_contam_', pct, '%')]]
    pass(
      !anyDuplicated(final$tract_geoid) &&
        setequal(final$tract_geoid, test$tracts$tract_geoid[test$tracts$in_old_final & n_test > 0]),
      str_glue('Final file has the expected {scales::comma(nrow(final))} tracts')
    )
    pass(identical(setdiff(names(final), 'n_ucmr_estimates'), names(old_final)),
         'Final file has the same columns as before, plus n_ucmr_estimates')

    covars <- names(old_final) |> str_subset('_weighted$', negate = TRUE)
    pass(
      same_table(
        in_order(final, covars),
        in_order(filter(old_final, tract_geoid %in% final$tract_geoid), covars)
      ),
      'Covariates are unchanged'
    )

    final_contams <- setdiff(names(final)[str_detect(names(final), '_weighted$')],
                             paste0(syr_contams, '_weighted'))
    pass(
      same_values(final[final_contams],
                  tract[match(final$tract_geoid, tract$tract_geoid), paste0(contams, '_weighted')], 0) &&
        same_values(final[paste0(syr_contams, '_weighted')],
                    syr[match(final$tract_geoid, syr$tract_geoid), paste0(syr_contams, '_weighted')], 0),
      'Estimates in the final file match the weighted files'
    )

    tibble(build, cutoff = paste0(pct, '%'), tracts = nrow(final), columns = ncol(final),
           people = sum(final$tract_total_pop), dropped = nrow(old_final) - nrow(final))
  }) |>
    list_rbind()
}) |>
  list_rbind()

cli::cli_h1('Summary')
print(counts, width = Inf)
cli::cli_alert_success('All tests passed')
