# Plan: stop counting unmeasured water systems as zero

Written 2026-12-17. **Status: done.** R the same day; Joe ran the SAS export and its checks 2026-12-22,
and moved the pre-fix SAS datasets to the shared folder's `archive` sub-folder. What was
built is described in `documentation/v2_changes.md`. It differs from the plan below in two ways:

- Joe asked for **two datasets per build, at 50% and 70%**, instead of one cutoff. Their files have
  `_cut50` / `_cut70` in the name, so the tract files from before the fix were not overwritten.
- The measured-share files also give the number of people and systems measured. Arsenic and TTHM have
  their own.

The rest of this note is the original plan. Background, with examples on real tracts:
`quarto/wgt_issue_rprex/wgt_issue_rprex.qmd`.

## The problem

`03_add_population_weights.R` sets each system's weight to its share of the people on *all* UCMR
systems in the tract. It then adds up value × weight with `na.rm = TRUE`. A system with no value for a
contaminant drops out of the sum, but its people stay in the weights. It counts as 0, so the tract
estimate is too low.

Example: tract `06037403405`, `pfoa_3_medpws`. Systems with a value serve 35.1% of the people.
The current estimate is 0.000427. The average over measured systems is about 0.00122.

The existing coverage filter (`pws_coverage_proportion >= .5`) doesn't catch this. It counts people on
a system in *any* UCMR round, whether or not that system has a value for the contaminant.

## The fix

For each contaminant, separately:

1. **Average:** take the population-weighted mean over only the systems with a value.
2. **Cutoff:** keep the estimate only if the people on those systems are at least X% of the tract's
   total population (`tract_total_pop`). Otherwise set that estimate to missing.

```
people_measured = sum(bg_wgt_pop where value is not missing)
estimate        = sum(value * bg_wgt_pop, where value is not missing) / people_measured
measured_share  = people_measured / tract_total_pop
final           = estimate if measured_share >= cutoff, else missing
```

## Decided

| # | Decision |
|---|---|
| 1 | Fix the average in `03`. The 2010 and 2000 builds both run through it, so both change. |
| 2 | The cutoff is one setting in `_config.R`. Default 0.5, "at least", and don't round the share before comparing. |
| 3 | `03` also writes a separate file with each tract's measured share for each contaminant. Don't add these columns to the main dataset. |
| 4 | Arsenic and TTHM (`derive_tract_weighted_syr_estimates.R`) get the same average and the same cutoff. |
| 5 | Leave the tract detect / non-detect flags as they are. Document that a flag can be filled in where the estimate is missing. |
| 6 | No new version. Keep the `_v2` and `_tr2000` names and overwrite those files. Never touch v1. |
| 7 | Leave the PWS-level files alone, including `contam_pws_level` in `03`. They write systems with no value as 0. This is known and out of scope. |

## Confirm first

Joe answered 2 and 3 on 2026-12-17. **The cutoff is still open.**

1. **What cutoff?** Still open. Joe asked to compare 50% and 70% first. Results:
   `quarto/agents/compare_methods/compare_methods.qmd`, from
   `code/weight_contam_flow/checks/check_cutoffs_50_vs_70.R`.
2. **Answered: yes**, as long as the new rule drops everything the old one does. Tested: it does, at 50%
   and 70%, in both builds. **Remove the old coverage filter?** Joe plans to keep only the new rule. At a cutoff of 50% or
   higher, any tract that fails the old rule also fails the new one for every contaminant. Below 50%
   that isn't true, and some tracts the old filter dropped would come back.
3. **Answered: yes, and report how many.** 2010: 21 at 50%, 4,805 at 70%. 2000: 30 at 50%, 4,192 at 70%.
   **Drop tracts where every weighted UCMR estimate is missing?** Recommended: yes. Otherwise tracts
   the old filter removed stay in as rows with no UCMR estimates. This can also drop a tract that
   passed the old filter, if no single contaminant reaches the cutoff.

   Suggested method: `03` adds a count of non-missing weighted estimates per tract (for example
   `n_contam_reported`), and `05` and the SAS scripts keep rows where it is above 0.

## Changes by file

Line numbers are from 2026-12-17. Check them before editing.

| File | Change |
|---|---|
| `code/weight_contam_flow/_config.R` | Add the cutoff setting, with a comment, and list it in the header. |
| `code/weight_contam_flow/03_add_population_weights.R` | Lines 262-286 build the weights and `_weighted` columns; 311-326 sum them to the tract. Replace with the average and cutoff above. Write the measured-share file using `out_sfx`. |
| `code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R` | Same change. The sum is at line 305. `tract_total_pop` is already joined in `pws_populations`. |
| `code/weight_contam_flow/05_combine_covars.R` | Line 132: replace the old filter, per "Confirm first". Update the comments at 93-96 and 126-128. |
| `code/weight_contam_flow/save_sas_files_v2.sas` | Line 77: same filter change. Update the comments at 74 and 84. |
| `code/weight_contam_flow/save_sas_files_tr2000.sas` | Line 37: same filter change. Update the comments at 31 and 45. |
| `code/weight_contam_flow/checks/` | See below. |
| `documentation/v2_changes.md`, `documentation/tr2000_build.md` | Describe the fix, the cutoff, the detect flag caveat and the new row counts. |

Don't change `save_sas_files.sas` (v1).

### Watch out for

- `weighted.mean(x, w, na.rm = TRUE)` returns `NaN` when every value is missing. Write it as missing.
- Keep the output column names, the rounding to 9 decimals, and `na = ""` in `write_csv`. With `NA`
  text in the CSV, SAS reads the column as character.
- `pws_coverage_proportion` is rounded to 3 decimals, so 49.95% passes the old filter. A few tracts
  can differ between the rules for that reason alone.
- `pws_coverage_proportion` should stay in the output even if it's no longer used as the filter.

### Checks to update

These use the old filter, or may recalculate estimates the old way:

- `check_2010_v2.R`: lines 123-124, 163, 236
- `check_tr2000_build.R`: lines 306-307, 691
- `check_sas_tract_outputs.R`: lines 26-30, 165, 227
- `check_hand_tract_weights.R`: line 261 (not in git yet)

`show_missing_as_zero.R` and the reprex `.qmd` document the bug. The `.qmd` stops with an error if the
final file doesn't match the old method, so it won't render once v2 is overwritten. Keep the rendered
HTML, and ask Joe before changing either file.

## How to verify

**Before rerunning, copy the current `_v2` and `_tr2000` CSVs somewhere safe.** They get overwritten,
and they're the baseline for the comparison. This includes the `_v2` and `_tr2000` arsenic / TTHM files.

1. Hand-check tract `06037403405` (2010), `pfoa_3_medpws`: about 0.00122 before the cutoff, and missing
   after it at 50% (its measured share is 35.1%). `dcpa_medpws` should still have a value.
2. Every estimate falls between the lowest and highest system values in its tract (allow for rounding).
3. Where every system in a tract has a value and the tract passes the cutoff, the estimate is unchanged.
4. No estimate goes from missing to non-missing.
5. Detect flags and population columns are unchanged. So are the PWS-level files.
6. At a 50% cutoff, the 2010 counts match this table. It covers the 54,011 tracts that pass the old
   filter, before `05` removes special land use tracts.

| Contaminant | Has a value now | Passes new rule | Becomes missing | Passes, value changes |
|---|---|---|---|---|
| `dcpa_medpws` (UCMR 1) | 46,157 | 42,272 | 3,885 | 5,281 |
| `pfoa_3_medpws` (UCMR 3) | 52,158 | 49,838 | 2,320 | 4,104 |
| `haa5_medpws` (UCMR 4) | 52,214 | 49,969 | 2,245 | 4,126 |
| `pfoa_5_medpws` (UCMR 5) | 53,934 | 53,585 | 349 | 1,015 |
| `pfoa_35_medpws` (UCMR 3 + 5) | 53,997 | 53,732 | 265 | 813 |

**Counted after the rerun** in `quarto/agents/compare_methods/compare_methods.qmd`: every contaminant
(arsenic and TTHM included) in both builds and at both cutoffs ("Every contaminant, both builds"), and
the tracts where every UCMR estimate is missing ("How many tracts drop out"). Final row counts are in
`v2_changes.md`.

## Run order

For each build (2010 is the default; for 2000, `Sys.setenv(CENSUS_VINTAGE = "2000")` in a new R session):

1. `03_add_population_weights.R`
2. `derive_tract_weighted_syr_estimates.R`
3. `05_combine_covars.R`
4. Update and run the checks, then review the results with Joe
5. The SAS export, **run by Joe**

`04_tidy_results_data.R` reads the results too, so rerun it if the long files are still in use.

## Limits for the agent

- **Don't run the SAS scripts or write to the shared OneDrive folder.** The v2 SAS files there were
  written 2026-12-14. Leave `write_shared_outputs` as `FALSE`. (As it turned out, the export doesn't
  overwrite them: the new datasets have `_cut50` / `_cut70` names, so Joe archived the old ones by hand.)
- A hook blocks commands that touch the Drexel file server. A recursive search of `code/` triggered it,
  because `code/covariates_prep/get_2008_pm25_data.R` mentions the server. Don't work around the hook.
  If it blocks something you need, ask Joe to run it.
- Don't read or load `.Renviron` or any credential file. Run R with `Rscript --no-environ`.
- Don't commit or push unless Joe asks.
