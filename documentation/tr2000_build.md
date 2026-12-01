# 2000 Census Tract Build

Rebuilds the weighted tract-level UCMR contaminant dataset on **2000** census
block groups and tracts instead of 2010. Everything else in the method is
unchanged. This doc records what was decided, how to run it, and what's parked
for later pieces.

Branch: `tract2000` (worktree at `.claude/worktrees/tract2000`).

## Decisions

| Topic | Decision |
|---|---|
| Purpose | The final file links to data already keyed on 2000 tracts, so every column must be on 2000 tract IDs. |
| Approach | Full native rebuild: 2000 block groups + tracts with 2000 SF1 population (`P001001`), re-intersected with water systems and re-weighted. No 2010→2000 crosswalk of results. |
| Method | Identical to 2010: AK & HI included; same projections (5070 / 3338 / 3759); UCMR-only denominators; NTNCs excluded from weights; same block group overlap normalisation; ≥50% coverage threshold; same EPA v3 boundaries. |
| Census source | `tidycensus::get_decennial(year = 2000, sumfile = "sf1", geometry = TRUE)` using the 2000 cartographic boundary (cb `*_d00`) files. This matches 2010, where Amber's block groups and the 2010 tracts were also tidycensus cb output. |
| API load | No explicit county loop. With no `county` argument, tidycensus sends one call per state for block groups. That's about 51 calls for tracts + 51 for block groups nationally. |
| DuckDB | A separate file, `data/tract00_water_system_db.duckdb`. Water system tables (CWS + NTNC, CONUS/AK/HI) are copied from the 2010 DB attached read-only. The 2010 DB is never written to. A leftover 2010 table name fails loudly instead of silently mixing vintages. |
| Code | `code/weight_contam_flow/_config.R` reads `CENSUS_VINTAGE` (default `"2000"` on this branch for convenience; **must go back to `"2010"` before merging**) and sets the table suffix (`10`/`00`), DB path, output suffix (`""`/`_tr2000`), and whether OneDrive writes are allowed. Scripts 00–03 source it. With the default flipped back, `main` runs as 2010 exactly as before. |
| Outputs (this piece) | `data/results/weighted_tract_level_ucmr_contam_wide_tr2000.csv` (+ the PWS-level `_tr2000` CSV 03 also writes) and SAS `outlib.wtd_tract_ucmr_contam_tr2000` (coverage ≥ 0.5; shortened because SAS names max out at 32 characters). Column names unchanged (`tract_geoid` etc.). **No OneDrive writes from R for 2000** until reviewed. |
| Worktree data | `data/` (11 GB, gitignored) is a directory junction to the main checkout's `data/`. Every new file has a `00` / `_tr2000` name so nothing from 2010 is overwritten. |

## One-time setup (in the worktree)

1. **Link `data/`** (PowerShell or cmd, from anywhere):

   ```
   cmd /c mklink /J "C:\git\epa_water_stuff\.claude\worktrees\tract2000\data" "C:\git\epa_water_stuff\data"
   ```

   > ⚠️ **Before removing this worktree**, delete the junction with
   > `cmd /c rmdir "C:\git\epa_water_stuff\.claude\worktrees\tract2000\data"`.
   > That removes only the link. Never `rm -rf` / `Remove-Item -Recurse` the
   > worktree while the junction exists: some tools follow junctions and would
   > delete the real 11 GB `data/` folder.

2. **R**: open R 4.5.2 (matches `renv.lock`) with the working directory set to the
   worktree root. `.Rprofile` was copied in so renv activates. Run
   `renv::restore()` once; it links packages from the global renv cache.

3. **Check `here`** resolves to the worktree, not the main checkout:
   `here::dr_here()` should report `.../.claude/worktrees/tract2000`.

4. **Census API key**: RStudio picks it up from your home `.Renviron`. From
   `Rscript`, load it first:
   `readRenviron("C:/Users/js5466/OneDrive - Drexel University/Documents/.Renviron")`.
   `00_convert_to_geoparquet.R` stops early if it's missing.

## Run order

On this branch `_config.R` defaults to `"2000"`, so nothing needs setting. Every
script prints `Census vintage 2000 | DuckDB: data/tract00_water_system_db.duckdb | ...`
when it loads the config. If it says 2010, stop.

> **Before merging into `main`:** flip the default in `_config.R` back to `"2010"`.

| Step | Script | Notes |
|---|---|---|
| 0 | `00_convert_to_geoparquet.R` | Pulls 2000 tracts **and** block groups. Caches each state under `data/source_data/census_boundaries/{tracts,block_groups}/by_state_00/`, so re-running resumes. Writes `tract00_national.parquet`, `bg00_national.parquet`. |
| ✓ | `checks/check_tr2000_build.R` §1–2 | Population totals (281,421,906), tract = sum of block groups, ID lengths, tract code ranges. |
| 1 | `01_ingest_shapefiles_duckdb.R` | CONUS block groups + tracts → new DB. Skips water systems for 2000. |
| 1 | `01_ingest_AK_HI_duckdb.R` | AK & HI block groups + tracts. |
| 1d | `01d_copy_water_tables.R` | Copies the 6 water system tables from the 2010 DB (close any 2010 R sessions first). **Skip `01c`**, which only runs for 2010. |
| 2 | `02_intersect_census_pws.R` | The long one: all spatial intersections. |
| ✓ | `checks/check_tr2000_build.R` §3 | UCMR systems matched vs 2010, block group weight sums. |
| 3 | `03_add_population_weights.R` | Weights + `_tr2000` CSVs in `data/results/`. |
| ✓ | `checks/check_tr2000_build.R` §4–5 | 2000 vs 2010: served pop per PWS, coverage, national means, Delaware. |
| SAS | `save_sas_files_tr2000.sas` | After review. Writes the `_tr2000` SAS dataset to the shared folder. |

`00b_prepare_ucmr_dat.R` isn't needed: 03 used to read its output but never used it,
so that read was dropped.

## Changes to existing scripts (2010 behaviour unchanged)

- `00`: state-by-state cached pull helper with retries. Adds block groups for 2000.
- `01`, `01_AK_HI`: read the vintage's tract/block group files. Table names use `{vint}`. Water-system ingest only for 2010.
- `01c`: stops unless vintage is 2010.
- `02`: all table names use `{vint}`.
- `03`: table/column names use `{vint}` (block group / tract area columns are renamed
  internally to `block_group_area` / `tract_area`; neither reaches the outputs).
  Output names use the suffix. OneDrive writes are gated by `write_shared_outputs`.
  The unused `pws_dat` read was removed.
  **Duplicate-PWSID fix:** six PWSIDs have identical repeated rows in the water tables
  (01's `st_union` fix keeps every row), which inflated block-group weights. `03` now
  drops exact repeats (`bg_pws_dedup`) before summing, and de-duplicates
  `water_sys_pop_served`. The delivered 2010 data has this bug: see
  [issue #7](https://github.com/joesimeone/epa_water_stuff/issues/7).

## Parked for later pieces

- **Missed block group intersections (decision pending)**: DuckDB's `SPATIAL_JOIN` in `02` drops some
  real block group × PWS intersections (~1% of pairs in the 2000 build, ~2% in 2010). Proposed fix and
  tested query in [issue #8](https://github.com/joesimeone/epa_water_stuff/issues/8). Decide before
  delivering the 2000 results.

- **Covariates** (ACS, PM2.5, tree canopy, NDVI, smoking): answers pending.
  - PM2.5: use your existing crosswalk.
  - HEAT has 2000-tract tree canopy code (`C:\git\nlds\Annual_NLCD\code\02_get_zonal_stats.R` → `mrlc/data/tract00_zonal_stats/`); confirm outputs exist.
  - Smoking: a few 2000 county codes (Clifton Forge VA 51560; AK 02201, 02232, 02280) aren't in the 2010 county list.
- **Arsenic / TTHM** (`code/epa_6yr_treview/derive_tract_weighted_syr_estimates.R`):
  not yet parameterised. It's also missing the duplicate-PWSID fix that 03 has (commit `465f4cb`).
- **05 tract-type filters**: the 98xxxx / 99xxxx ranges are 2010 conventions. Set the 2000
  filters from the code-range table in the checks §2. That table shows they **don't carry over**:
  in 2000, 99xxxx is 1,551 tracts / 6.3M people and 98xxxx is 1,351 tracts / 5.3M people (nearly
  all populated), while the 122 zero-population water tracts are coded `000000`. Applying the 2010
  filters to 2000 would drop ~11.6M people.
- **05 file names (overwrite risk)**: 05 hardcodes its input (`weighted_tract_level_ucmr_contam_wide.csv`)
  and output (`ucmr_tract_exposure_covariates.csv`) with no vintage suffix. `data/` is a junction to the
  main checkout, so running 05 for 2000 as-is would overwrite the 2010 covariates CSV, and
  `save_sas_files.sas` / `save_sas_files_tst.sas` would then push it over the 2010 SAS dataset on
  OneDrive. Source `_config.R` and add `{out_sfx}` to both before running 05 for 2000.
- **04 (Shiny long files)** and the **covariate-joined final file + its data dictionary**.
