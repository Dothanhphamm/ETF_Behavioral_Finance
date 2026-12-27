# Bond ETF flows and performance (EC207)

This repository contains the Stata code and reported outputs for the bond ETF paper. The analysis examines return chasing, flow persistence, and subsequent peer-relative returns. The main paper workflow was run in StataSE on December 18, 2026; its exported CSVs match the LaTeX tables at the displayed precision.

## Layout

- `code/EC207_all_paper_analysis_complete.do`: consolidated paper analysis, table CSV exports, and three figure exports.
- `code/model_2_iv.do` and `code/model_2_iv_robustness.do`: earlier and audited daily IV specifications.
- `code/flow_first_stage_frequencies.do`: weekly, monthly, quarterly, and annual flow-persistence regressions.
- `code/EC207_Build_HY_IG_Indices.do`: construction of the IG/HY index input used as the session calendar by the consolidated script.
- `code/Return_Chasing_Extensions.do`: earlier return-chasing and subsequent-return extensions.
- `Model_2_IV/nyse_sessions.csv`: NYSE session calendar used in the IV and frequency scripts.
- `output/stata/table*.csv`: machine-readable estimates and summary statistics.
- `output/latex/ec207_bond_etf_paper.tex` and `output/latex/figures/`: paper source and figures.

## Inputs and run order

The licensed Bloomberg extract `FI_ETF_Daily_Trading_With_Volatility_HB.dta` is **not distributed here**. Place an authorized copy at the repository root. The consolidated script also expects `output/stata/EC207_HY_IG_Indices_Wide.dta`, which is generated from the extract by `code/EC207_Build_HY_IG_Indices.do`; set that script's `OUTDIR` to `output/stata` before running it. The index builder has an optional calendar input that can be omitted when unavailable. Review its calendar and AUM unit checks before use.

Run Stata from the repository root, with `reghdfe` and its dependencies available:

```stata
do code/EC207_all_paper_analysis_complete.do
```

The consolidated run writes `output/stata/EC207_all_paper_analysis.log`, the table CSVs, and the figure PDFs. Its paths are relative to the repository root. The daily IV and frequency scripts can also be run separately; they read `Model_2_IV/nyse_sessions.csv`.

The paper's Table 2 reports the 63-session Method A standard error as 0.0015, matching the Stata export (0.001467 before rounding). The underlying Bloomberg data and generated `.dta` files are omitted because the raw extract is licensed and the generated files can be rebuilt.
