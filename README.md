# Bond ETF flows and performance (EC207)

This repository contains the Stata code and reported outputs for *Return Chasing and Subsequent Performance in Bond ETFs*. We use a daily panel of U.S. bond ETFs from January 2016 through October 2026. The main paper workflow was run in StataSE on December 18, 2026; its exported CSVs match the LaTeX tables at the displayed precision.

## Research questions and approach

1. **Do ETFs attract inflows after outperforming category peers?** We regress daily net flow, scaled by prior-day assets, on the preceding 21- or 63-session peer-relative return and yesterday's flow. The regressions include fund controls, ETF fixed effects, and trading-day fixed effects. We check two ways of treating extreme returns and compare investment-grade and high-yield ETFs.
2. **Do inflows persist?** We compare OLS with an IV specification in which flow at `t-2` instruments flow at `t-1`. The outcomes are current flow and cumulative normalized flow over the next 21 trading sessions. Controls end at `t-3`; both stages include ETF and category-by-day fixed effects. Separately, weekly, monthly, quarterly, and annual regressions relate flow at `t-1` to flow at `t-3`, with controls at `t-4` and ETF and category-by-period fixed effects.
3. **What happens to relative returns after inflows?** We regress future peer-relative returns on current flow, past peer-relative returns, controls, ETF and day effects. An interaction tests whether inflows strengthen any reversal of past performance. The main daily specifications use Driscoll–Kraay standard errors to account for dependence from overlapping return windows.

## Main findings

- A one-percentage-point higher peer-relative return over the prior 21 sessions predicts 0.0177 percentage points more daily net flow as a share of prior-day assets. The 21-session return-chasing slope is 0.0179 for investment-grade ETFs and 0.0355 for high-yield ETFs in the credit-quality split.
- Daily flow persistence is positive. On the matched IV sample of 951,801 ETF-days, the first-stage slope is 0.0628 (HAC F = 271.2). The 2SLS slopes are 0.795 for current flow and 10.775 for cumulative flow over the next 21 sessions, versus OLS slopes of 0.0746 and 0.7594. Weekly flow is positively associated with flow two weeks later (0.0811); the two-month estimate is inconclusive (0.0161, p = 0.132); the two-quarter estimate is negative (-0.0786). The annual estimate is also negative but is exploratory.
- A one-percentage-point higher current normalized flow predicts a 0.0153-percentage-point lower peer-relative return over the next 21 sessions, about 1.5 basis points. Evidence that inflows amplify reversals of past performance is limited.

## Interpretation limits

These are fund-level associations. Net creations and redemptions measure primary-market activity, while many investors trade existing ETF shares in the secondary market. The flow results therefore cannot identify investor imitation or herding directly. The IV estimates require `t-2` flow to affect later flow only through `t-1` flow, conditional on controls and fixed effects. Persistent fund-specific demand, gradual portfolio adjustments, or a direct effect of earlier flow could violate that condition; a strong first stage does not establish instrument validity. The frequency regressions change both the aggregation window and the lag, so they cannot pinpoint when persistence fades. The annual regression has only six outcome years. Finally, weaker returns after inflows are consistent with temporary price pressure, but changing risk exposure, liquidity, or fund-specific news could also explain the pattern.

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
