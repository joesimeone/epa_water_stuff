#' PURPOSE:
#'   Average water system values up to the tract. Used by
#'   03_add_population_weights.R (UCMR) and
#'   code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R (arsenic, TTHM),
#'   so both follow the same rule.
#'
#' THE RULE, for each contaminant separately:
#'   1. Average over only the systems WITH a value, weighted by the people each
#'      one serves in the tract. A system with no value is left out of both the
#'      top and the bottom of the average. (Before December 2026 its people
#'      stayed in the bottom, so it counted as 0 and pulled the estimate down.)
#'   2. Keep the estimate only if the people on those systems are at least
#'      `cutoff` of the tract's total population. Otherwise it's missing.
#'
#' INPUT: one row per tract x water system, with tract_geoid, tract_total_pop,
#'   bg_wgt_pop (people the system serves in the tract) and the contaminant columns.
#'
#' OUTPUT: a list of two tables, one row per tract
#'   estimates  {contaminant}_weighted, after the cutoff
#'   measured   the same for every cutoff. For each contaminant:
#'                {contaminant}_share    people measured / tract_total_pop
#'                {contaminant}_people   people on systems with a value
#'                {contaminant}_systems  number of systems with a value
#'              Suffixes are short because SAS names max out at 32 characters.
#' ==========================================================================

average_to_tract <- function(dat, contam_cols, cutoff) {
  has_value <- !is.na(as.matrix(dat[contam_cols]))
  values <- as.matrix(dat[contam_cols])
  values[!has_value] <- 0 # only so the sum works; these rows add no people below

  sum_by_tract <- \(x) rowsum(x, dat$tract_geoid)

  value_people <- sum_by_tract(values * dat$bg_wgt_pop)
  people <- sum_by_tract(has_value * dat$bg_wgt_pop)
  systems <- sum_by_tract(has_value * 1)

  tract_geoid <- rownames(people)
  tract_total_pop <- dat$tract_total_pop[match(tract_geoid, dat$tract_geoid)]
  share <- people / tract_total_pop

  #' The share is compared unrounded
  estimates <- round(value_people / people, 9)
  estimates[systems == 0 | share < cutoff] <- NA_real_

  as_tract_table <- function(x, suffix) {
    colnames(x) <- paste0(contam_cols, suffix)
    dplyr::bind_cols(tract_geoid = tract_geoid, tibble::as_tibble(x))
  }

  list(
    estimates = as_tract_table(estimates, "_weighted"),
    measured = as_tract_table(round(share, 9), "_share") |>
      dplyr::left_join(as_tract_table(round(people, 3), "_people"), by = "tract_geoid") |>
      dplyr::left_join(as_tract_table(systems, "_systems"), by = "tract_geoid")
  )
}
