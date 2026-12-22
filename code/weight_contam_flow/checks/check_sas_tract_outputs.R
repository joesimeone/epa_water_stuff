#' PURPOSE:
#'   Check the delivered tract-level SAS datasets for the 2000 build and 2010 v2.
#'   Run after save_sas_files_tr2000.sas / save_sas_files_v2.sas.
#'
#'     Section 1  each SAS dataset vs the CSV it was imported from: rows, columns,
#'                column types, every value, tract IDs
#'     Section 2  contents: coverage filter, value ranges, states present
#'     Section 3  within a year: combined file vs weighted-contaminant file
#'     Section 4  2000 vs 2010 v2: columns, covered population, missing shares,
#'                population-weighted means (printed, for eyeballing)
#'
#'   Read-only. Each check is recorded as pass / fail; the summary at the end
#'   lists failures and the script stops with an error if there are any.
#'   Known issues in the source data (listed under `known issues` below) are
#'   reported as "noted" and don't fail the run. Needs only R (haven), not SAS.
#' ==========================================================================

library(tidyverse)
library(haven)

#' shared_dir only; nothing here depends on CENSUS_VINTAGE
source(here::here('code', 'weight_contam_flow', '_config.R'))

results_dir <- here::here('data', 'results')

#' One row per tract dataset, at both coverage cutoffs. `filter_cov`:
#' save_sas_files_*.sas keeps tracts with n_ucmr_estimates > 0 for the
#' weighted-contaminant file; the combined file is already filtered by 05.
datasets <- tribble(
  ~year , ~kind      , ~sas                       , ~csv                                           , ~filter_cov ,
  "2000", "contam"   , "wtd_tract_ucmr_tr2000"    , "weighted_tract_level_ucmr_contam_wide_tr2000" , TRUE        ,
  "2000", "combined" , "ucmr_tract_covars_tr2000" , "ucmr_tract_exposure_covariates_tr2000"        , FALSE       ,
  "2010", "contam"   , "wtd_tract_ucmr_v2"        , "weighted_tract_level_ucmr_contam_wide_v2"     , TRUE        ,
  "2010", "combined" , "ucmr_tract_covars_v2"     , "ucmr_tract_exposure_covariates_v2"            , FALSE
) |>
  cross_join(tibble(cutoff = c("50", "70"))) |>
  mutate(
    sas = paste0(sas, "_cut", cutoff),
    csv = paste0(csv, "_cut", cutoff, ".csv")
  )

#' Columns that exist in only one year's combined file
year_only_cols <- list(
  "2000" = c("aland00", "statefp00", "pm25_w_coverage"),
  "2010" = c("aland10", "statefp10")
)

#' ID columns that must stay zero-padded text (proc import reads them as
#' numbers and drops the leading zero unless the SAS script pads them back)
id_cols <- c(tract_geoid = 11, co_geoid = 5, statefp10 = 2, statefp00 = 2)

#' Known issues: reported, not failed.
#'   ndvi_max > 1: a few tracts' maximum is driven by bad Landsat pixels
#'   (7 covered tracts in each year, also in v1; ndvi_mean / ndvi_median are fine).
#'   Arsenic / TTHM missing 8-13%: too few people on systems with a Six-Year
#'   Review value.
known_ndvi_max_over_1 <- 10
known_syr_missing <- .15
syr_cols <- c("arsenic_fin_median_weighted", "tthm_fin_median_weighted")

#' 50 states + DC
expected_states <- c(
  "01", "02", "04", "05", "06", "08", "09", "10", "11", "12", "13", "15", "16",
  "17", "18", "19", "20", "21", "22", "23", "24", "25", "26", "27", "28", "29",
  "30", "31", "32", "33", "34", "35", "36", "37", "38", "39", "40", "41", "42",
  "44", "45", "46", "47", "48", "49", "50", "51", "53", "54", "55", "56"
)

## =======================================================================
# Helpers ----
## =======================================================================

checks <- tibble(section = character(), dataset = character(), check = character(),
                 status = character(), detail = character())

#' status: "pass", "fail", or "noted" (a known issue: shown, doesn't fail the run)
record <- function(section, dataset, check, pass, detail = "", known = FALSE) {
  status <- if (isTRUE(pass)) "pass" else if (known) "noted" else "fail"
  detail <- as.character(detail)
  checks <<- add_row(checks, section = section, dataset = dataset, check = check,
                     status = status, detail = detail)
  switch(
    status,
    pass = cli::cli_alert_success("{dataset}: {check} {.emph {detail}}"),
    noted = cli::cli_alert_warning("{dataset}: {check} {.strong NOTED (known issue)} {detail}"),
    fail = cli::cli_alert_danger("{dataset}: {check} {.strong FAILED} {detail}")
  )
}

read_sas_tbl <- function(name) {
  read_sas(file.path(shared_dir, str_glue("{name}.sas7bdat"))) |>
    zap_labels() |>
    zap_formats() |>
    zap_widths()
}

#' CSV as SAS should have seen it: IDs as text, missing = blank or NA
read_csv_tbl <- function(file) {
  read_csv(
    file.path(results_dir, file),
    col_types = cols(tract_geoid = col_character(), .default = col_guess()),
    guess_max = Inf,
    show_col_types = FALSE,
    progress = FALSE
  )
}

coverage_col <- function(d) {
  intersect(c("pws_coverage_proportion", "cws_coverage_proportion"), names(d))[1]
}

#' Columns whose values differ between two tables matched on tract_geoid.
#' Numbers: equal to a relative 1e-12. Text: equal after trimming (SAS pads).
value_mismatches <- function(a, b, cols) {
  m <- inner_join(
    select(a, tract_geoid, all_of(cols)),
    select(b, tract_geoid, all_of(cols)),
    by = "tract_geoid", suffix = c(".a", ".b")
  )
  bad <- map_int(set_names(cols), \(cn) {
    x <- m[[str_glue("{cn}.a")]]
    y <- m[[str_glue("{cn}.b")]]
    if (is.numeric(x) && is.numeric(y)) {
      same <- (is.na(x) & is.na(y)) |
        (!is.na(x) & !is.na(y) & abs(x - y) <= 1e-12 * pmax(1, abs(y)))
    } else {
      x <- coalesce(str_trim(as.character(x)), "")
      y <- coalesce(str_trim(as.character(y)), "")
      same <- x == y
    }
    sum(!same)
  })
  bad[bad > 0]
}

fmt_bad <- function(bad, n = 5) {
  if (!length(bad)) return("")
  shown <- head(bad, n)
  out <- paste0(names(shown), " (", shown, ")", collapse = ", ")
  if (length(bad) > n) out <- paste0(out, ", ... ", length(bad) - n, " more")
  out
}

sas <- list()

## =======================================================================
# 1. SAS dataset vs its CSV ----
## =======================================================================

cli::cli_h1("1. SAS datasets vs their CSVs")

for (i in seq_len(nrow(datasets))) {
  d <- datasets[i, ]
  sas_path <- file.path(shared_dir, str_glue("{d$sas}.sas7bdat"))
  csv_path <- file.path(results_dir, d$csv)
  cli::cli_h2(d$sas)

  record("1", d$sas, "SAS dataset exists", file.exists(sas_path))
  record("1", d$sas, "CSV exists", file.exists(csv_path), d$csv)
  if (!file.exists(sas_path) || !file.exists(csv_path)) next

  record(
    "1", d$sas, "SAS written after its CSV",
    file.mtime(sas_path) > file.mtime(csv_path),
    str_glue("SAS {format(file.mtime(sas_path), '%Y-%m-%d %H:%M')}, ",
             "CSV {format(file.mtime(csv_path), '%Y-%m-%d %H:%M')}")
  )

  s <- read_sas_tbl(d$sas)
  csv <- read_csv_tbl(d$csv)
  if (d$filter_cov) csv <- filter(csv, n_ucmr_estimates > 0)
  sas[[d$sas]] <- s

  record("1", d$sas, "same rows as CSV", nrow(s) == nrow(csv),
         str_glue("SAS {scales::comma(nrow(s))}, CSV {scales::comma(nrow(csv))}"))

  missing_cols <- setdiff(names(csv), names(s))
  extra_cols <- setdiff(names(s), names(csv))
  record("1", d$sas, "same column names as CSV",
         !length(missing_cols) && !length(extra_cols),
         str_glue("{ncol(s)} columns",
                  "{if (length(missing_cols)) paste0('; not in SAS: ', paste(missing_cols, collapse = ', ')) else ''}",
                  "{if (length(extra_cols)) paste0('; only in SAS: ', paste(extra_cols, collapse = ', ')) else ''}"))

  #' The NA / Inf problem: a numeric CSV column that SAS imported as text
  common <- intersect(names(csv), names(s))
  num_in_csv <- common[map_lgl(csv[common], is.numeric)]
  text_in_sas <- num_in_csv[!map_lgl(s[num_in_csv], is.numeric)]
  record("1", d$sas, "numeric CSV columns are numeric in SAS", !length(text_in_sas),
         if (length(text_in_sas)) str_glue("{length(text_in_sas)} text: {fmt_bad(set_names(rep(1L, length(text_in_sas)), text_in_sas))}")
         else str_glue("{length(num_in_csv)} numeric columns"))

  id <- s$tract_geoid
  record("1", d$sas, "tract_geoid has no blanks or duplicates",
         !anyNA(id) && all(id != "") && !anyDuplicated(id))
  record("1", d$sas, "same tracts as CSV", setequal(id, csv$tract_geoid))

  #' tract, county and state IDs: text of the right width, digits only
  ids <- intersect(names(id_cols), names(s))
  #' A missing ID is blank in SAS; only filled-in values have to be padded digits
  bad_ids <- ids[!map_lgl(ids, \(cn) {
    x <- s[[cn]]
    is.character(x) && all(str_detect(x[!is.na(x) & x != ""], str_glue("^[0-9]{{{id_cols[[cn]]}}}$")))
  })]
  record("1", d$sas, "ID columns are zero-padded text", !length(bad_ids),
         if (length(bad_ids)) {
           paste0(bad_ids, " (", map_chr(bad_ids, \(cn) class(s[[cn]])[1]), ", e.g. ",
                  map_chr(bad_ids, \(cn) as.character(s[[cn]][1])), ")", collapse = ", ")
         } else paste(ids, collapse = ", "))

  #' IDs that failed the format check above are left out, so a numeric co_geoid
  #' fails once, not twice. Padded IDs are compared like any other column.
  cols <- setdiff(common, c("tract_geoid", bad_ids))
  bad <- value_mismatches(s, csv, cols)
  record("1", d$sas, "every value matches CSV", !length(bad),
         if (length(bad)) fmt_bad(bad) else str_glue("{length(cols)} columns"))
}

if (!length(sas)) stop("No SAS datasets could be read; nothing more to check.", call. = FALSE)

## =======================================================================
# 2. Contents ----
## =======================================================================

cli::cli_h1("2. Contents")

for (nm in names(sas)) {
  s <- sas[[nm]]
  cli::cli_h2(nm)

  cov <- coverage_col(s)
  record("2", nm, str_glue("{cov} between 0.5 and 1"),
         all(!is.na(s[[cov]]) & s[[cov]] >= .5 & s[[cov]] <= 1 + 1e-9),
         str_glue("range {round(min(s[[cov]], na.rm = TRUE), 3)}-{round(max(s[[cov]], na.rm = TRUE), 3)}"))

  record("2", nm, "tract_total_pop > 0", all(!is.na(s$tract_total_pop) & s$tract_total_pop > 0),
         str_glue("{scales::comma(sum(s$tract_total_pop))} people"))

  contam <- names(s)[str_detect(names(s), "_weighted$")]
  neg <- map_int(set_names(contam), \(cn) sum(s[[cn]] < 0, na.rm = TRUE))
  record("2", nm, "contaminant values not negative", !any(neg > 0),
         if (any(neg > 0)) fmt_bad(neg[neg > 0]) else str_glue("{length(contam)} columns"))

  all_missing <- contam[map_lgl(s[contam], \(x) all(is.na(x)))]
  record("2", nm, "no contaminant column entirely missing", !length(all_missing),
         paste(all_missing, collapse = ", "))

  props <- intersect(
    c("race_whitenh", "race_blacknh", "race_asiannh", "race_hisp", "race_multiplenh",
      "race_othernh", "pov_allage", "pct_hsplus", "prop_no_cws", "prop_no_pws",
      "pm25_w_coverage"),
    names(s)
  )
  out_of_range <- map_int(set_names(props), \(cn) sum(s[[cn]] < 0 | s[[cn]] > 1 + 1e-9, na.rm = TRUE))
  if (length(props)) {
    record("2", nm, "proportions between 0 and 1", !any(out_of_range > 0),
           if (any(out_of_range > 0)) fmt_bad(out_of_range[out_of_range > 0]) else str_glue("{length(props)} columns"))
  }

  if ("ndvi_mean" %in% names(s)) {
    ndvi <- c(s$ndvi_mean, s$ndvi_median)
    record("2", nm, "ndvi_mean / ndvi_median between -1 and 1", all(ndvi >= -1 & ndvi <= 1, na.rm = TRUE))
    n_over <- sum(s$ndvi_max > 1, na.rm = TRUE)
    record("2", nm, "ndvi_max between -1 and 1", n_over == 0,
           str_glue("{n_over} tracts above 1 (max {round(max(s$ndvi_max, na.rm = TRUE), 2)})"),
           known = n_over <= known_ndvi_max_over_1 && min(s$ndvi_max, na.rm = TRUE) >= -1)
  }

  states <- unique(str_sub(s$tract_geoid, 1, 2))
  record("2", nm, "all 50 states + DC present, nothing else",
         setequal(states, expected_states),
         str_glue("missing: {paste(setdiff(expected_states, states), collapse = ', ')}; ",
                  "unexpected: {paste(setdiff(states, expected_states), collapse = ', ')}"))
}

## =======================================================================
# 3. Combined file vs weighted-contaminant file, same year ----
## =======================================================================

cli::cli_h1("3. Combined vs weighted contaminants, same year")

year_cutoffs <- distinct(datasets, year, cutoff)

for (i in seq_len(nrow(year_cutoffs))) {
  yr <- year_cutoffs$year[i]
  pct <- year_cutoffs$cutoff[i]
  ds <- filter(datasets, year == yr, cutoff == pct)
  contam_nm <- ds$sas[ds$kind == "contam"]
  comb_nm <- ds$sas[ds$kind == "combined"]
  if (!all(c(contam_nm, comb_nm) %in% names(sas))) next
  ct <- sas[[contam_nm]]
  cb <- sas[[comb_nm]]
  label <- str_glue("{yr} combined, {pct}% cutoff")

  #' 05 also drops water / special-use tracts, so the combined file can be smaller
  record("3", label, "every combined tract is in the weighted file",
         all(cb$tract_geoid %in% ct$tract_geoid),
         str_glue("combined {scales::comma(nrow(cb))}, weighted {scales::comma(nrow(ct))}"))

  #' 05 renames columns: pws -> cws, lower case, and UCMR 5 names get _5
  #' (fts62_ -> fts62_5_ etc.). Apply the same renames, then compare.
  ct_renamed <- ct |>
    rename_with(\(x) x |>
      str_replace_all("pws", "cws") |>
      str_to_lower() |>
      str_replace("^(fts62|pfba|pfhxa|pfpea)_", "\\1_5_"))
  not_carried <- setdiff(names(ct_renamed), names(cb))
  record("3", label, "every weighted-file column is in the combined file", !length(not_carried),
         paste(not_carried, collapse = ", "))

  shared <- setdiff(intersect(names(cb), names(ct_renamed)), "tract_geoid")
  bad <- value_mismatches(cb, ct_renamed, shared)
  record("3", label, "contaminant and coverage values match the weighted file", !length(bad),
         if (length(bad)) fmt_bad(bad) else str_glue("{length(shared)} columns"))
}

## =======================================================================
# 4. 2000 vs 2010 v2 ----
## =======================================================================

cli::cli_h1("4. 2000 vs 2010 v2")

for (pct in unique(datasets$cutoff)) {
  cli::cli_h2("{pct}% cutoff")
  comb <- list(
    `2000` = sas[[paste0("ucmr_tract_covars_tr2000_cut", pct)]],
    `2010` = sas[[paste0("ucmr_tract_covars_v2_cut", pct)]]
  )
  if (any(map_lgl(comb, is.null))) next

  only00 <- setdiff(names(comb$`2000`), names(comb$`2010`))
  only10 <- setdiff(names(comb$`2010`), names(comb$`2000`))
  record("4", paste0("combined files, ", pct, "%"), "columns differ only by the expected year-specific ones",
         setequal(only00, year_only_cols$`2000`) && setequal(only10, year_only_cols$`2010`),
         str_glue("only 2000: {paste(only00, collapse = ', ')}; only 2010: {paste(only10, collapse = ', ')}"))

  pop <- map_dbl(comb, \(d) sum(d$tract_total_pop))
  record("4", paste0("combined files, ", pct, "%"), "covered population within 15% between years",
         abs(pop[["2000"]] / pop[["2010"]] - 1) < .15,
         str_glue("2000: {scales::comma(pop[['2000']])}, 2010: {scales::comma(pop[['2010']])}"))

  covars <- c("medhhinc", "pov_allage", "pct_hsplus", "race_whitenh", "race_blacknh",
              "race_hisp", "pop_density_sqkm", "arsenic_fin_median_weighted",
              "tthm_fin_median_weighted", "tree_can", "ndvi_mean", "mean_pm25_value",
              "smoking_prev")
  covars <- intersect(covars, intersect(names(comb$`2000`), names(comb$`2010`)))

  summ <- imap(comb, \(d, yr) {
    map(covars, \(cn) tibble(
      covariate = cn,
      year = yr,
      wmean = weighted.mean(d[[cn]], d$tract_total_pop, na.rm = TRUE),
      missing = mean(is.na(d[[cn]]))
    )) |> list_rbind()
  }) |> list_rbind()

  cmp <- summ |>
    pivot_wider(names_from = year, values_from = c(wmean, missing)) |>
    mutate(pct_diff = wmean_2000 / wmean_2010 - 1)

  cli::cli_alert_info("Population-weighted means and missing shares (for eyeballing)")
  print(cmp, n = Inf)

  #' Same year of exposure data on different tract boundaries: means should be close.
  #' Income is in 2009 vs 2010 dollars, so allow for that.
  far <- filter(cmp, abs(pct_diff) > .10)
  record("4", paste0("combined files, ", pct, "%"), "pop-weighted means within 10% between years", !nrow(far),
         if (nrow(far)) paste0(far$covariate, " (", scales::percent(far$pct_diff, .1), ")", collapse = ", ") else "")

  hi_missing <- filter(cmp, !covariate %in% syr_cols, missing_2000 > .02 | missing_2010 > .02)
  record("4", paste0("combined files, ", pct, "%"), "no covariate more than 2% missing (except arsenic / TTHM)", !nrow(hi_missing),
         if (nrow(hi_missing)) paste(hi_missing$covariate, collapse = ", ") else "")

  syr <- filter(cmp, covariate %in% syr_cols)
  record("4", paste0("combined files, ", pct, "%"),
         str_glue("arsenic / TTHM under {scales::percent(known_syr_missing)} missing and within 1 point between years"),
         all(syr$missing_2000 < known_syr_missing & syr$missing_2010 < known_syr_missing &
               abs(syr$missing_2000 - syr$missing_2010) < .01),
         paste0(syr$covariate, " ", scales::percent(syr$missing_2000, .1), " / ",
                scales::percent(syr$missing_2010, .1), collapse = "; "))
}

## =======================================================================
# Summary ----
## =======================================================================

cli::cli_h1("Summary")
counts <- count(checks, status)
cli::cli_alert_info(
  "{sum(checks$status == 'pass')} passed, {sum(checks$status == 'noted')} noted (known issues), {sum(checks$status == 'fail')} failed"
)

not_passed <- filter(checks, status != "pass")
if (nrow(not_passed)) print(select(not_passed, status, section, dataset, check, detail), n = Inf, width = Inf)

if (any(checks$status == "fail")) {
  stop(sum(checks$status == "fail"), " check(s) failed; see above.", call. = FALSE)
}
