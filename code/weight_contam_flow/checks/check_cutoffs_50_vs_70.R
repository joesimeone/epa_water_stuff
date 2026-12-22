#' PURPOSE:
#'   Compare the current ("old") tract estimates with the planned fix
#'   (documentation/agents/missing_as_zero_fix_plan.md) at two cutoffs, 50% and 70%.
#'
#'     old   value x people, over the people on ALL UCMR systems in the tract.
#'           Tract kept if pws_coverage_proportion >= .5
#'     new   average over only the systems WITH a value for that contaminant.
#'           Estimate kept if those systems' people / tract_total_pop >= cutoff.
#'           Tract kept if at least one weighted UCMR estimate is left
#'
#'   Runs both builds (2010 v2 and 2000), for every UCMR contaminant plus
#'   arsenic and TTHM. Stops if any test fails.
#'
#'   The "old" side comes from the files written before the fix, which have no
#'   cutoff in their names (_v2.csv, _tr2000.csv). 03 and 05 no longer write
#'   those, so keep them to be able to rerun this. check_cutoff_datasets.R then
#'   compares the pipeline's new files with the results saved here.
#'
#'   Reads the pipeline's inputs and outputs; changes none of them. Writes one
#'   file, read by quarto/agents/compare_methods/compare_methods.qmd:
#'     data/results/compare_methods/cutoff_comparison.rds
#' ==========================================================================

library(tidyverse)
library(duckdb)

source(here::here('code', 'weight_contam_flow', '_config.R')) # for shared_dir

cutoffs <- c('50%' = .5, '70%' = .7)

builds <- tribble(
  ~build, ~vint, ~sfx,      ~db,                              ~covar_dir,
  '2010', '10',  '_v2',     'tract_water_system_db_v2.duckdb', 'covariates',
  '2000', '00',  '_tr2000', 'tract00_water_system_db.duckdb',  'covariates_tr2000'
)

ucmr <- haven::read_sas(file.path(shared_dir, 'ucmrcombined_pwscoded.sas7bdat'))

syr <- read_csv(
  here::here('data', 'covariates', 'epa_6yr_review', 'arsenic_tthm_medians.csv'),
  show_col_types = FALSE
)

read_tracts <- function(...) {
  read_csv(
    here::here('data', ...),
    col_types = cols(tract_geoid = col_character()),
    guess_max = Inf,
    show_col_types = FALSE
  )
}

pass <- function(ok, msg) {
  if (!isTRUE(ok)) stop('FAILED: ', msg, call. = FALSE)
  cli::cli_alert_success(msg)
}

## =======================================================================
# 1. Old and new estimates for one build ----
## =======================================================================

compare_build <- function(build, vint, sfx, db, covar_dir) {
  cli::cli_h1('{build} build')

  # 1.1 People served per tract x system, as in 03 -------------------------
  con <- dbConnect(duckdb(), here::here('data', db), read_only = TRUE)
  on.exit(dbDisconnect(con, shutdown = TRUE))

  served <- dbGetQuery(con, str_glue(
    "SELECT DISTINCT GEOID, PWSID, value, overlap_area,
            block{vint}_group_5070_area AS bg_area
     FROM weighting.us_bg{vint}_group_pws_v3"
  )) |>
    as_tibble() |>
    filter(PWSID %in% ucmr$PWSID) |>
    summarise(
      share = sum(overlap_area) / first(bg_area),
      pop = first(value),
      .by = c(GEOID, PWSID)
    ) |>
    mutate(share = share / pmax(sum(share), 1), .by = GEOID) |>
    mutate(tract_geoid = str_sub(GEOID, 1, 11)) |>
    summarise(people = sum(pop * share), .by = c(tract_geoid, PWSID)) |>
    filter(people != 0) |>
    arrange(tract_geoid)

  # 1.2 What the pipeline wrote --------------------------------------------
  written <- read_tracts('results', str_glue('weighted_tract_level_ucmr_contam_wide{sfx}.csv'))
  written_syr <- read_tracts(
    covar_dir, 'epa_6yr_review', str_glue('weighted_tract_level_syr6_contam_wide{sfx}.csv')
  )
  final_old <- read_tracts('results', str_glue('ucmr_tract_exposure_covariates{sfx}.csv'))

  ucmr_contams <- names(written) |> str_subset('_weighted$') |> str_remove('_weighted$')
  syr_contams <- c('arsenic_fin_median', 'tthm_fin_median')

  # 1.3 Sum to the tract: one matrix per quantity (tract x contaminant) ----
  values <- cbind(
    as.matrix(ucmr[match(served$PWSID, ucmr$PWSID), ucmr_contams]),
    as.matrix(syr[match(served$PWSID, syr$pwsid), syr_contams])
  )
  has_value <- !is.na(values)
  by_tract <- \(x) rowsum(x, served$tract_geoid, reorder = FALSE)

  value_people <- by_tract(replace(values, !has_value, 0) * served$people)
  people_measured <- by_tract(has_value * served$people)
  systems_missing <- by_tract(1 * !has_value)
  people_all <- by_tract(served$people)[, 1]

  tracts <- tibble(tract_geoid = rownames(value_people)) |>
    left_join(
      select(written, tract_geoid, tract_total_pop, pws_coverage_proportion, n_pws_ucmr),
      by = 'tract_geoid'
    ) |>
    mutate(
      passes_old = pws_coverage_proportion >= .5,
      in_old_final = tract_geoid %in% final_old$tract_geoid,
      #' Same tract types 05 removes
      special_land_use = build == '2010' & str_sub(tract_geoid, 6, 7) == '98'
    )

  none <- people_measured == 0
  old <- round(replace(value_people / people_all, none, NA), 9)
  new <- round(replace(value_people / people_measured, none, NA), 9)
  measured_share <- people_measured / tracts$tract_total_pop # not rounded

  kept <- map(cutoffs, \(x) !none & measured_share >= x)

  # 1.4 Tests --------------------------------------------------------------
  pass(
    setequal(tracts$tract_geoid, written$tract_geoid) && !anyNA(tracts$tract_total_pop),
    'Same tracts as the pipeline, all with a population'
  )

  from_files <- cbind(
    as.matrix(written[match(tracts$tract_geoid, written$tract_geoid), paste0(ucmr_contams, '_weighted')]),
    as.matrix(written_syr[match(tracts$tract_geoid, written_syr$tract_geoid), paste0(syr_contams, '_weighted')])
  )
  pass(
    all(is.na(from_files) == is.na(old)) && max(abs(from_files - old), na.rm = TRUE) < 1e-8,
    'Recalculated old estimates match the files the pipeline wrote, for every contaminant'
  )
  pass(
    setequal(
      tracts$tract_geoid[tracts$passes_old & !tracts$special_land_use],
      final_old$tract_geoid
    ),
    'Old filter gives the same tracts as the current final dataset'
  )

  #' Joe's condition for removing the old filter
  for (x in names(cutoffs)) {
    pass(
      !any(kept[[x]][!tracts$passes_old, ]),
      str_glue('At {x}, every tract the old filter drops has no estimate under the new rule')
    )
  }

  pass(all(kept[['50%']] | !kept[['70%']]), 'Everything kept at 70% is also kept at 50%')
  pass(!any(is.na(old) & kept[['50%']]), 'No estimate goes from missing to non-missing')

  same <- systems_missing == 0
  pass(
    all(abs(old - new)[same & !none] < 1e-8),
    'Where every system has a value, old and new are equal'
  )
  pass(all((new - old)[!none] > -1e-8), 'The new estimate is never lower than the old one')

  #' Lowest and highest system value in each tract
  in_range <- map_lgl(seq_len(ncol(values)), \(j) {
    ok <- has_value[, j]
    v <- values[ok, j]
    g <- match(served$tract_geoid[ok], tracts$tract_geoid)
    o <- order(g, v)
    g <- g[o]
    v <- v[o]
    lowest <- v[!duplicated(g)]
    highest <- v[!duplicated(g, fromLast = TRUE)]
    est <- new[unique(g), j]
    all(est >= lowest - 1e-8 & est <= highest + 1e-8)
  })
  pass(all(in_range), 'Every new estimate is between its lowest and highest system value')

  if (build == '2010') {
    i <- match('06037403405', tracts$tract_geoid)
    pass(
      abs(new[i, 'pfoa_3_medpws'] - .00122) < 5e-6 &&
        !kept[['50%']][i, 'pfoa_3_medpws'] &&
        kept[['50%']][i, 'dcpa_medpws'],
      'Hand-checked tract 06037403405 matches the plan'
    )

    #' Verification table in the plan (tracts passing the old filter, before 05
    #' removes special land use)
    plan <- tribble(
      ~contam, ~has_now, ~passes, ~changes,
      'dcpa_medpws', 46157, 42272, 5281,
      'pfoa_3_medpws', 52158, 49838, 4104,
      'haa5_medpws', 52214, 49969, 4126,
      'pfoa_5_medpws', 53934, 53585, 1015,
      'pfoa_35_medpws', 53997, 53732, 813
    )
    p <- tracts$passes_old
    got <- tibble(
      contam = plan$contam,
      has_now = colSums(!none[p, plan$contam]),
      passes = colSums(kept[['50%']][p, plan$contam]),
      changes = colSums((kept[['50%']] & !same)[p, plan$contam])
    )
    print(left_join(plan, got, by = 'contam', suffix = c('_plan', '_here')), width = Inf)
    pass(
      all(got$has_now == plan$has_now, got$passes == plan$passes),
      'Counts at 50% match the table in the plan'
    )
  }

  # 1.5 Tracts left with no weighted UCMR estimate -------------------------
  for (x in names(cutoffs)) {
    tracts[[paste0('n_contam_', x)]] <- rowSums(kept[[x]][, ucmr_contams])
  }

  list(
    tracts = tracts,
    old = old,
    new = new,
    measured_share = measured_share,
    systems_missing = systems_missing,
    covars = final_old |> select(-matches('weighted$|detect')),
    flags = written |> select(tract_geoid, ends_with('_detectpws'))
  )
}

results <- pmap(builds, compare_build) |> set_names(builds$build)

## =======================================================================
# 2. 50% vs 70%, in brief ----
## =======================================================================

dropped <- imap(results, \(r, build) {
  map(names(cutoffs), \(x) {
    t <- filter(r$tracts, in_old_final)
    n_left <- t[[paste0('n_contam_', x)]]
    tibble(
      build = build,
      cutoff = x,
      tracts_now = nrow(t),
      all_ucmr_missing = sum(n_left == 0),
      tracts_after = sum(n_left > 0),
      people_lost = sum(t$tract_total_pop[n_left == 0])
    )
  }) |>
    list_rbind()
}) |>
  list_rbind()

cli::cli_h1('Tracts dropped because every weighted UCMR estimate is missing')
print(dropped, width = Inf)

out_dir <- here::here('data', 'results', 'compare_methods')
fs::dir_create(out_dir)
write_rds(
  list(results = results, dropped = dropped, cutoffs = cutoffs),
  file.path(out_dir, 'cutoff_comparison.rds'),
  compress = 'gz'
)
cli::cli_alert_success('All tests passed')
