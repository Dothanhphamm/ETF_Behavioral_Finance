* EC207 BOND ETF PAPER — ONE-FILE ANALYSIS CODE
*
* Run from EC207_ETF_Work. Required inputs:
*   FI_ETF_Daily_Trading_With_Volatility_HB.dta
*   output/stata/EC207_HY_IG_Indices_Wide.dta (NYSE session calendar)
*   Model_2_IV/nyse_sessions.csv (same calendar for IV/frequencies)
*
* Paper map:
*   Table 1: matched IV-sample descriptive statistics
*   Table 2 / Figure 1: return chasing, Methods A and B
*   Table 3: daily first stage, reduced form, OLS, and 2SLS
*   Table 4 / Figure 2: weekly through annual flow predictability
*   Table 5 / Figure 3: flows and subsequent peer-relative returns
*   Text/appendix: credit-quality split, IV checks, bandwidth,
*       category-by-day effects, and AUM-control sensitivity
*
* Result CSV files go in output/stata/.
* Three figure PDFs go in output/latex/figures/.
* One Stata log goes in output/stata/.
* Table CSVs hold estimates; LaTeX controls their printed formatting.
* All paths are relative; no personal names or machine-specific paths.

* RQ1 and RQ3: reproduce the cleaned daily baseline and extensions.
* Run the entire do-file, not isolated lines containing local macros.

clear all
set more off
capture log close

* Run from the project directory containing the Bloomberg data.
confirm file "FI_ETF_Daily_Trading_With_Volatility_HB.dta"
confirm file "output/stata/EC207_HY_IG_Indices_Wide.dta"
confirm file "Model_2_IV/nyse_sessions.csv"
use "FI_ETF_Daily_Trading_With_Volatility_HB.dta", clear
log using "output/stata/EC207_all_paper_analysis.log", text replace

* STEP 0. REPRODUCE CLEANED DAILY BASELINE (REFERENCE SPECIFICATIONS)
* This section is retained from Baseline_cleaned.do.
* Display complete variable names
describe, fullnames

* Inspect key variables and their distributions
summarize return_gross_pct return_net_pct aum fund_flow ///
    eqy_sh_out px_volume, detail

* Inspect ETF classifications
tab new_category, missing
tab hb_rating_class_focus, missing

* Confirm unique ETF-day observations
isid ticker trade_date


* Extract the previously established NYSE calendar
preserve

use "output/stata/EC207_HY_IG_Indices_Wide.dta", clear

keep trade_date session
isid trade_date
isid session

sort trade_date
* Report the actual number of trading sessions
count

* Check the calendar's date range
summarize trade_date, format

* Verify unique dates and session identifiers
isid trade_date
isid session

* Verify consecutive trading session numbering
sort trade_date
assert session == session[1] + _n - 1
tempfile nyse_calendar
save `nyse_calendar'

restore

* Retain actual NYSE trading sessions
merge m:1 trade_date using `nyse_calendar', ///
    keep(match) nogen

* Exclude leveraged ETFs from regressions and category benchmarks.
* Drop the entire ticker if it is flagged as leveraged on any observation.
bysort ticker: egen byte leveraged_etf = max(upper(strtrim(fund_leverage)) == "Y")
drop if leveraged_etf == 1
drop leveraged_etf

* Create numerical ETF identifier
egen etf_id = group(ticker)

* Declare panel structure
xtset etf_id session

* Examine panel balance
xtdescribe

* Examine distribution of observations per ETF
bysort etf_id: gen T_i = _N
egen tag_etf = tag(etf_id)

summarize T_i if tag_etf, detail

/// Decision: Use trading sessions rather than calendar dates. This ensures that L. and F. refer to previous and subsequent trading sessions, without treating weekends or holidays as gaps.///

* Construcing Fund flows and controls

* Convert percentage returns to decimal returns
gen double ret = return_gross_pct / 100

* Exclude economically invalid returns
replace ret = . if ret < -1

* Conversion factors: verify Bloomberg units before proceeding
scalar flow_to_aum = 1
scalar shares_multiplier = 1000000
* Bloomberg FUND_CLASS_ASSETS and FUND_FLOW are already in millions.
* EQY_SH_OUT is in millions; PX_VOLUME is in individual shares.
* No further AUM conversion is needed; 1 denotes $1 million (USD).
scalar min_aum_millions = 1

* Restore panel sorting
xtset etf_id session

* Daily net flows as percentage of previous-day AUM
gen double flow_pct = 100 * fund_flow * flow_to_aum ///
    / L.aum if L.aum > 0 & L.aum < .

* Preserve raw normalized flows for the data diagnostics.
clonevar flow_pct_raw = flow_pct

* Require at least $1 million in previous-session AUM.
* Keep the trading-calendar rows and return history intact.
gen byte aum_eligible = L.aum >= min_aum_millions & !missing(L.aum)
replace flow_pct = . if !aum_eligible

* Log fund size
gen double ln_aum = ln(aum) if aum > 0

* Daily turnover in percentage terms
gen double turnover = 100 * px_volume ///
    / (eqy_sh_out * shares_multiplier) ///
    if eqy_sh_out > 0 & eqy_sh_out < . & px_volume >= 0

* Identify full bid-ask spread variable name
unab spreadvar : average_bid_a*
gen double spread = `spreadvar'

* Inspect constructed variables
summarize ret flow_pct ln_aum turnover spread, detail
/*Decisions:
- Normalize flows by lagged AUM to facilitate comparisons across ETFs of different sizes.
- Use log AUM to account for skewness in fund size.
- Retain both inflows and outflows.
- No winsorization or imputation yet.
- Lag the controls in the regressions to reduce simultaneity concerns.///
*/ 


* Winsorization after the initial summary and before constructing benchmarks.
* Preserve the unmodified daily variables.
* Daily returns: pooled 0.1st and 99.9th percentiles.
* Normalized flows, turnover and spread: pooled 1st and 99th percentiles.
* Estimate cutoffs on observations satisfying the lagged-AUM screen.
* Apply cutoffs to nonmissing values; do not impute missing observations.
foreach v in ret flow_pct turnover spread {
    clonevar `v'_prewinsor = `v'
    if "`v'" == "ret" {
        quietly _pctile `v' if aum_eligible, percentiles(0.1 99.9)
    }
    else {
        quietly _pctile `v' if aum_eligible, percentiles(1 99)
    }
    local lo = r(r1)
    local hi = r(r2)
    display "`v' winsorization cutoffs: " `lo' "  " `hi'
    quietly replace `v' = `lo' if `v' < `lo' & !missing(`v')
    quietly replace `v' = `hi' if `v' > `hi' & !missing(`v')
}

* Log AUM is not winsorized. Returns and volatility below use cleaned ret.
summarize ret flow_pct ln_aum turnover spread, detail

* 4. Construct category-level return benchmarks
/*Since we are studying all fixed-income ETFs, we will use new_category rather than the IG/HY classification.
I recommend constructing a leave-one-out, lagged-AUM-weighted category benchmark. This prevents an ETF's own performance from mechanically influencing its benchmark. 
*/ 


* Identify each fund's investment category
egen category_id = group(new_category)

* Eligible benchmark constituents
gen byte eligible = !missing(category_id, L.aum) ///
    & aum_eligible

* Constituents with valid returns
gen byte valid = eligible & !missing(ret)

* Eligible and reporting lagged AUM
gen double eligible_aum = cond(eligible, L.aum, 0)
gen double weight_aum = cond(valid, L.aum, 0)

* Weighted return contribution
gen double weighted_ret = cond(valid, weight_aum * ret, 0)

* Category-level daily totals
bysort category_id session: egen double cat_eligible = ///
    total(eligible_aum)

bysort category_id session: egen double cat_aum = ///
    total(weight_aum)

bysort category_id session: egen double cat_ret = ///
    total(weighted_ret)

bysort category_id session: egen cat_n = total(valid)

* Remove each ETF's own contribution
gen double peer_aum = cat_aum - weight_aum
gen double peer_eligible = cat_eligible - eligible_aum
gen double peer_ret = cat_ret - weighted_ret
gen peer_n = cat_n - valid

* Leave-one-out benchmark return
gen double benchmark_ret = peer_ret / peer_aum ///
    if peer_aum > 0 & peer_n >= 2 ///
    & peer_eligible > 0 ///
    & peer_aum / peer_eligible >= 0.99 ///
    & !missing(category_id)

* Restore panel structure
xtset etf_id session

/* Decisions
- Daily rebalancing using previous-day AUM weights.
- At least two other reporting ETFs per benchmark.
- Minimum 99% return coverage of eligible peer AUM, consistent with our previous index methodology.
- Benchmark-relative performance separates ETF-specific performance from broader category performance.
This is an internally constructed peer benchmark, not an external bond index. ETFs without sufficient peers cannot enter the benchmark-relative regressions.  
*/ 


* 5. Construct past and forward returns

/* We are constructing compounded returns for the the next five days and also the past 21 days. We are trying to create a the dependent variable the t+5 and then regress it on the past 21 days returns ( independent variable). Decision: Compound the ETF and benchmark returns separately, then subtract them. We require complete return windows; missing sessions invalidate the corresponding window. */ 
* Initialize cumulative gross return factors
gen double past_etf = 1
gen double past_bench = 1


xtset etf_id session
* Compound returns from t-21 through t-1
forvalues j = 1/21 {
    quietly replace past_etf = ///
        past_etf * (1 + L`j'.ret)

    quietly replace past_bench = ///
        past_bench * (1 + L`j'.benchmark_ret)
}

* Past benchmark-relative performance (percentage points)
gen double past21 = 100 * (past_etf - past_bench)

* Initialize forward return factors
gen double future_etf = 1
gen double future_bench = 1

* Compound returns from t+1 through t+5
forvalues j = 1/5 {
    quietly replace future_etf = ///
        future_etf * (1 + F`j'.ret)
		quietly replace future_bench = ///
        future_bench * (1 + F`j'.benchmark_ret)
		}

* Forward benchmark-relative performance
gen double forward5 = 100 * (future_etf - future_bench)

* Inspect constructed returns
summarize past21 forward5, detail


* 6. Construct trailing realized volatility
/* Decision: Volatility is the standard deviation of daily ETF returns over the preceding 21 sessions, without annualization. It is already lagged by construction.*/ 
 
 
* Initialize sums for trailing return volatility
gen double sum_r = 0
gen double sum_r2 = 0

* Use the 21 sessions ending on t-1
forvalues j = 1/21 {
    quietly replace sum_r = sum_r + L`j'.ret
    quietly replace sum_r2 = sum_r2 + (L`j'.ret)^2
}

* Sample standard deviation of daily returns, in percent
gen double vol21_lag = 100 * ///
    sqrt(max(0, (sum_r2 - sum_r^2 / 21) / 20)) ///
    if !missing(sum_r, sum_r2)

* Summary statistics
summarize flow_pct past21 forward5 ln_aum ///
    spread turnover vol21_lag, detail

* Within and between variation
xtsum flow_pct past21 forward5 ln_aum ///
    spread turnover vol21_lag

	
* 7. Model 1 — Return chasing and flow persistence

/*
Flow_{i,t}={}&\alpha_i+\delta_t+\rho Flow_{i,t-1}+\beta R^{past}_{i,t-1}+ gamma'X_{i,t-1}+\epsilon_{i,t}
*/ 

* Check installed reghdfe version
which reghdfe

* Baseline: dynamic two-way fixed effects
* Driscoll-Kraay standard errors with 21 lags

reghdfe flow_pct L.flow_pct past21 ///
    L.ln_aum L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 22)

estimates store Model1

* Test return chasing
test past21 = 0

* Test flow persistence
test L.flow_pct = 0

* Record estimation sample
gen byte sample_m1 = e(sample)


* 8. Model 2 — Return reversal following inflows
/*

R^{forward}_{i,t}={}&\alpha_i+\delta_t+\beta_1R^{past}_{i,t-1} +\beta_2Flow_{i,t}+\beta_3(R^{past}_{i,t-1}\times Flow_{i,t})+\gamma'X_{i,t-1}+\epsilon_{i,t}

*/ 


* Baseline return reversal regression
reghdfe forward5 c.past21##c.flow_pct ///
    L.ln_aum L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 22)

estimates store Model2

* Test return reversal
test past21 = 0

* Test the interaction between past performance and flows
test c.past21#c.flow_pct = 0

* Record estimation sample
gen byte sample_m2 = e(sample)



* Find the 90th percentile of positive flows
* within the Model 2 estimation sample

summarize flow_pct if sample_m2 == 1 ///
    & flow_pct > 0 & flow_pct < ., detail

local p90 = r(p90)

* Marginal relationship between past and future returns
* evaluated at high inflow levels

lincom past21 + `p90' * c.past21#c.flow_pct




* Construct 21-day and 63-day forward returns
xtset etf_id session

* Construct monthly and quarterly forward returns
foreach h in 21 63 {

    gen double future_etf`h' = 1
    gen double future_bench`h' = 1

    forvalues j = 1/`h' {

        quietly replace future_etf`h' = ///
            future_etf`h' * (1 + F`j'.ret)

        quietly replace future_bench`h' = ///
            future_bench`h' * (1 + F`j'.benchmark_ret)
    }

    * Benchmark-relative compounded returns
    gen double forward`h' = ///
        100 * (future_etf`h' - future_bench`h')
		}

* 2. Construct 63-day past performance
gen double past_etf63 = 1
gen double past_bench63 = 1

* Compound returns over previous 63 trading sessions
forvalues j = 1/63 {

    quietly replace past_etf63 = ///
        past_etf63 * (1 + L`j'.ret)

    quietly replace past_bench63 = ///
        past_bench63 * (1 + L`j'.benchmark_ret)
}

* Quarterly benchmark-relative performance
gen double past63 = 100 * (past_etf63 - past_bench63)

* Examine distributions
summarize past21 past63 forward5 forward21 forward63, detail




* 3. Model 1 — Quarterly return chasing

reghdfe flow_pct L.flow_pct past63 ///
    L.ln_aum L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 64)

estimates store M1_63


* 4. Model 2 — Monthly and quarterly return reversals

* Monthly: 21-day past vs 21-day forward returns

reghdfe forward21 c.past21##c.flow_pct ///
    L.ln_aum L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 22)

estimates store M2_21


* Quarterly: 63-day past vs 63-day forward returns

reghdfe forward63 c.past63##c.flow_pct ///
    L.ln_aum L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 64)

estimates store M2_63

estimates table Model2 M2_21 M2_63, ///
    b(%9.4f) se(%9.4f) stats(N r2)


* STEP 2. WINSORIZE COMPOUNDED RETURNS INSTEAD OF DAILY RETURNS
* Keep the baseline sample rules, flow and control cleaning, and FE.
* Use original valid daily returns for BOTH the ETF and peer benchmark.
* Keep the baseline cleaned volatility control fixed to isolate the effect
* of changing the return construction. No daily return clipping in the
* alternative performance measures. Cap completed windows at pooled 1/99.

* Small reusable winsorization routine. No external package required.
* The if condition defines the cutoff sample; missing values stay missing.
* Apply the resulting bounds to all nonmissing values of the new variable.
capture program drop ec207_winsor
program define ec207_winsor
    syntax varname(numeric) [if] [in], GENerate(name) LOW(real) HIGH(real)
    marksample touse
    quietly count if `touse'
    if r(N) == 0 {
        display as error "No eligible observations for `varlist' cutoffs"
        exit 2000
    }
    quietly _pctile `varlist' if `touse', percentiles(`low' `high')
    local lo = r(r1)
    local hi = r(r2)
    clonevar `generate' = `varlist'
    quietly count if `touse' & `varlist' < `lo'
    local nlow = r(N)
    quietly count if `touse' & `varlist' > `hi' & !missing(`varlist')
    local nhigh = r(N)
    quietly replace `generate' = `lo' if `generate' < `lo' & !missing(`generate')
    quietly replace `generate' = `hi' if `generate' > `hi' & !missing(`generate')
    display as text "`generate': cutoffs = " as result `lo' "  " `hi' ///
        as text "; clipped in cutoff sample (low/high) = " as result `nlow' " / " `nhigh'
end

* STEP 2A. Reconstruct the raw-return category benchmark.
* Daily winsorization changes values, not missingness or eligibility.
* Thus the original valid constituents, weights and coverage remain valid.
xtset etf_id session
assert missing(ret_prewinsor) == missing(ret)
gen double raw_weighted_ret = cond(valid, weight_aum * ret_prewinsor, 0)
bysort category_id session: egen double raw_cat_ret = total(raw_weighted_ret)
gen double benchmark_raw = (raw_cat_ret - raw_weighted_ret) / peer_aum ///
    if !missing(benchmark_ret)
xtset etf_id session

* STEP 2B. Compound raw daily ETF and peer returns separately.
* Past: t-h through t-1. Forward: t+1 through t+h. Complete windows only.
foreach h in 21 63 {
    gen double alt_etf = 1
    gen double alt_peer = 1
    forvalues j = 1/`h' {
        quietly replace alt_etf = alt_etf * (1 + L`j'.ret_prewinsor)
        quietly replace alt_peer = alt_peer * (1 + L`j'.benchmark_raw)
    }
    gen double past`h'_raw = 100 * (alt_etf - alt_peer)
    assert missing(past`h'_raw) == missing(past`h')
    drop alt_etf alt_peer
    ec207_winsor past`h'_raw if aum_eligible, generate(past`h'_alt) low(1) high(99)
}
foreach h in 5 21 63 {
    gen double alt_etf = 1
    gen double alt_peer = 1
    forvalues j = 1/`h' {
        quietly replace alt_etf = alt_etf * (1 + F`j'.ret_prewinsor)
        quietly replace alt_peer = alt_peer * (1 + F`j'.benchmark_raw)
    }
    gen double forward`h'_raw = 100 * (alt_etf - alt_peer)
    assert missing(forward`h'_raw) == missing(forward`h')
    drop alt_etf alt_peer
    ec207_winsor forward`h'_raw if aum_eligible, generate(forward`h'_alt) low(1) high(99)
}
summarize past21 past21_raw past21_alt past63 past63_raw past63_alt, detail
summarize forward5_alt forward21_alt forward63_alt, detail

* STEP 2C. Re-estimate Model 1 with alternative past performance.
foreach h in 21 63 {
    local bw = `h' + 1
    reghdfe flow_pct L.flow_pct past`h'_alt ///
        L.ln_aum L.spread L.turnover vol21_lag, ///
        absorb(etf_id session) vce(dkraay `bw')
    estimates store M1A`h'
}

* STEP 2D. Re-estimate Model 2 with alternative past/forward performance.
foreach f in 5 21 63 {
    local p = cond(`f' == 63, 63, 21)
    local bw = `p' + 1
    reghdfe forward`f'_alt c.past`p'_alt##c.flow_pct ///
        L.ln_aum L.spread L.turnover vol21_lag, ///
        absorb(etf_id session) vce(dkraay `bw')
    estimates store M2A`f'
}

* Different variable names appear on separate rows in these comparisons.
estimates table Model1 M1A21 M1_63 M1A63, b(%9.4f) se(%9.4f) stats(N r2_within)
estimates table Model2 M2A5 M2_21 M2A21 M2_63 M2A63, ///
    b(%9.4f) se(%9.4f) stats(N r2_within)

* STEP 3. MODEL 2 WITHOUT THE INTERACTION TERM
* Hold past performance and controls fixed; estimate one common flow slope.
* Run for both baseline daily-winsorized returns and Step 2 alternative.
* A negative flow coefficient indicates lower future relative returns,
* not necessarily reversal of prior performance or a causal flow effect.
foreach f in 5 21 63 {
    local p = cond(`f' == 63, 63, 21)
    local bw = `p' + 1
    display as text "STEP 3: baseline returns, forward horizon `f'"
    reghdfe forward`f' past`p' flow_pct ///
        L.ln_aum L.spread L.turnover vol21_lag, ///
        absorb(etf_id session) vce(dkraay `bw')
    estimates store M2N`f'

    display as text "STEP 3: alternative returns, forward horizon `f'"
    reghdfe forward`f'_alt past`p'_alt flow_pct ///
        L.ln_aum L.spread L.turnover vol21_lag, ///
        absorb(etf_id session) vce(dkraay `bw')
    estimates store M2AN`f'
}
estimates table M2N5 M2N21 M2N63 M2AN5 M2AN21 M2AN63, ///
    keep(flow_pct) b(%9.4f) se(%9.4f) stats(N r2_within)

* STEP 4. WEEKLY AND MONTHLY PANEL REGRESSIONS
* Calendar weeks: Monday-Friday (actual NYSE sessions only).
* Calendar months: actual NYSE sessions in each month.
* Period flow = 100 * SUM(raw daily Bloomberg dollar flows) / AUM at t-1
* where t-1 is the trading session immediately preceding the period.
* Both raw flows and AUM are in millions. Do NOT sum daily flow percentages.
* Use complete daily flow observations (zero is valid; missing is not zero).
* Require >= $1m AUM at start of period; no further daily AUM denominator.
* Use raw ETF/peer returns, compound, then winsorize the finished windows.
* Period flow is winsorized at 1/99 AFTER aggregation. Lagged controls are
* known before the current period: last session's size/spread/turnover and
* trailing 21-day volatility as of the first session of the current period.
* Past returns exclude the entire current flow period; so do forward returns.
* Exclude first/last calendar periods conservatively to avoid partial edges.
* Weekly horizons: 1,4,13 weeks. Monthly horizons: 1,3 months.

foreach freq in W M {
    preserve
    display as text "STEP 4: aggregating frequency `freq'"
    xtset etf_id session
    keep etf_id session trade_date fund_flow aum ln_aum spread turnover ///
        vol21_lag ret_prewinsor benchmark_raw

    if "`freq'" == "W" {
        * A consecutive week index anchored on Monday, 4 January 1960.
        gen long period = floor((trade_date - td(04jan1960))/7)
        local horizons 1 4 13
        local prefix W
    }
    else {
        gen long period = mofd(trade_date)
        format period %tm
        local horizons 1 3
        local prefix MO
    }

    * Count sessions from the common calendar, not fund-level observations.
    egen byte calendar_tag = tag(session)
    bysort period: egen int expected = total(calendar_tag)
    bysort period: egen long first_session = min(session)
    quietly summarize period, meanonly
    local firstperiod = r(min)
    local lastperiod = r(max)
    xtset etf_id session

    * Capture values on the first calendar trading session only.
    * L. refers to the previous trading session, including prior periods.
    gen double start_aum = L.aum if session == first_session
    gen double size_pre = L.ln_aum if session == first_session
    gen double spread_pre = L.spread if session == first_session
    gen double turnover_pre = L.turnover if session == first_session
    gen double vol_pre = vol21_lag if session == first_session

    * Log gross factors permit exact compounding via sums. A -100% return
    * is handled separately as a zero gross factor, not as a missing day.
    gen double log_etf = ln(1 + ret_prewinsor) if ret_prewinsor > -1 & ret_prewinsor < .
    gen double log_peer = ln(1 + benchmark_raw) if benchmark_raw > -1 & benchmark_raw < .
    replace log_etf = 0 if ret_prewinsor == -1
    replace log_peer = 0 if benchmark_raw == -1
    gen byte zero_etf = ret_prewinsor == -1
    gen byte zero_peer = benchmark_raw == -1

    * Counts guard against collapse(sum) silently treating missing days as 0.
    collapse (sum) dollar_flow=fund_flow logsum_etf=log_etf logsum_peer=log_peer ///
        (count) n_flow=fund_flow n_etf=log_etf n_peer=log_peer ///
        (max) expected start_aum size_pre spread_pre turnover_pre vol_pre zero_etf zero_peer, ///
        by(etf_id period)
    drop if period == `firstperiod' | period == `lastperiod'
    isid etf_id period
    xtset etf_id period

    gen byte period_eligible = start_aum >= 1 & !missing(start_aum)
    gen double period_flow_raw = 100 * dollar_flow / start_aum ///
        if period_eligible & n_flow == expected
    gen double etf_factor = exp(logsum_etf) if n_etf == expected
    gen double peer_factor = exp(logsum_peer) if n_peer == expected
    replace etf_factor = 0 if zero_etf & n_etf == expected
    replace peer_factor = 0 if zero_peer & n_peer == expected
    ec207_winsor period_flow_raw if period_eligible, generate(period_flow) low(1) high(99)
    summarize expected period_flow_raw period_flow start_aum, detail
    xtsum period_flow

    * Construct past and future returns over complete consecutive periods.
    * Gross returns are compounded BEFORE clipping the horizon-level excess return.
    foreach h of local horizons {
        gen double pe = 1
        gen double pb = 1
        gen double fe = 1
        gen double fb = 1
        forvalues j = 1/`h' {
            quietly replace pe = pe * L`j'.etf_factor
            quietly replace pb = pb * L`j'.peer_factor
            quietly replace fe = fe * F`j'.etf_factor
            quietly replace fb = fb * F`j'.peer_factor
        }
        gen double past_raw = 100 * (pe - pb)
        gen double forward_raw = 100 * (fe - fb)
        ec207_winsor past_raw if period_eligible, generate(past_period) low(1) high(99)
        ec207_winsor forward_raw if period_eligible, generate(forward_period) low(1) high(99)
        drop pe pb fe fb past_raw forward_raw

        * DK bandwidth is in weeks/months, not days. Allow for overlap on both
        * sides of the flow period; use at least 4 weekly or 3 monthly lags.
        local bw = cond("`freq'" == "W", max(5, 2*`h'+1), max(4, 2*`h'+1))
        display as text "STEP 4: `freq', past/forward horizon `h', DK bandwidth `bw'"

        * Model 1: period flow persistence and return chasing.
        reghdfe period_flow L.period_flow past_period ///
            size_pre spread_pre turnover_pre vol_pre, ///
            absorb(etf_id period) vce(dkraay `bw')
        estimates store `prefix'1_`h'

        * Model 2: period flows and future return reversals, with interaction.
        reghdfe forward_period c.past_period##c.period_flow ///
            size_pre spread_pre turnover_pre vol_pre, ///
            absorb(etf_id period) vce(dkraay `bw')
        estimates store `prefix'2I_`h'

        * Model 2 additive: same sample and controls, without interaction.
        reghdfe forward_period past_period period_flow ///
            size_pre spread_pre turnover_pre vol_pre, ///
            absorb(etf_id period) vce(dkraay `bw')
        estimates store `prefix'2N_`h'
        drop past_period forward_period
    }

    * Display each frequency's tables before restoring the daily panel.
    if "`freq'" == "W" {
        estimates table W1_1 W1_4 W1_13, b(%9.4f) se(%9.4f) stats(N r2_within)
        estimates table W2I_1 W2I_4 W2I_13 W2N_1 W2N_4 W2N_13, ///
            b(%9.4f) se(%9.4f) stats(N r2_within)
    }
    else {
        estimates table MO1_1 MO1_3, b(%9.4f) se(%9.4f) stats(N r2_within)
        estimates table MO2I_1 MO2I_3 MO2N_1 MO2N_3, ///
            b(%9.4f) se(%9.4f) stats(N r2_within)
    }
    restore
}

* STEP 5. IG/HY HETEROGENEITY AND FORMAL WALD TESTS (DAILY PANEL)
* Restore cleaned daily sample. Only this step restricts to IG and HY.
* Use Bloomberg holdings-based rating snapshot (not historical ratings).
* Keep original broad-category benchmarks and common date fixed effects.
* IG = 0 (reference), HY = 1. No-restriction/unclassified excluded.
* Allow key slopes to differ; hold control slopes common across groups.
* Report pooled Wald tests; separate significance levels are not a test
* of coefficient equality. Group main effect is absorbed by ETF FE.
xtset etf_id session
gen byte hy = .
replace hy = 0 if strtrim(hb_rating_class_focus) == "Investment Grade"
replace hy = 1 if strtrim(hb_rating_class_focus) == "Speculative Grade/High Yield"
label define ec207_hy 0 "IG" 1 "HY", replace
label values hy ec207_hy
tab hy if tag_etf, missing

* Use explicit lagged flow variable for factor-variable interactions.
gen double lag_flow_het = L.flow_pct

* Run both return construction variants (baseline and Step 2 alternative).
foreach variant in B A {
    local suffix ""
    if "`variant'" == "A" local suffix "_alt"

    * STEP 5A. Model 1: compare past-return and flow-persistence slopes.
    foreach h in 21 63 {
        local p past`h'`suffix'
        local bw = `h' + 1
        display as text "STEP 5A: variant `variant', past horizon `h'"
        reghdfe flow_pct ib0.hy##(c.`p' c.lag_flow_het) ///
            L.ln_aum L.spread L.turnover vol21_lag if inlist(hy,0,1), ///
            absorb(etf_id session) vce(dkraay `bw')
        estimates store H1`variant'`h'

        * IG slope, HY slope, and Wald test of equality.
        lincom `p'
        lincom `p' + 1.hy#c.`p'
        test 1.hy#c.`p' = 0
        lincom lag_flow_het
        lincom lag_flow_het + 1.hy#c.lag_flow_het
        test 1.hy#c.lag_flow_het = 0
    }

    * STEP 5B. Model 2: allow all three key slopes to differ by rating group.
    foreach f in 5 21 63 {
        local h = cond(`f' == 63, 63, 21)
        local p past`h'`suffix'
        local y forward`f'`suffix'
        local bw = `h' + 1
        display as text "STEP 5B: variant `variant', forward horizon `f'"
        reghdfe `y' ib0.hy##c.`p'##c.flow_pct ///
            L.ln_aum L.spread L.turnover vol21_lag if inlist(hy,0,1), ///
            absorb(etf_id session) vce(dkraay `bw')
        estimates store H2`variant'`f'

        * Wald tests: IG vs HY differences in each key slope.
        test 1.hy#c.`p' = 0
        test 1.hy#c.flow_pct = 0
        test 1.hy#c.`p'#c.flow_pct = 0
        test (1.hy#c.`p' = 0) (1.hy#c.flow_pct = 0) (1.hy#c.`p'#c.flow_pct = 0)

        * Group-specific slopes: past performance at zero flows;
        * flow at zero past performance; and past x flow interaction.
        lincom `p'
        lincom `p' + 1.hy#c.`p'
        lincom flow_pct
        lincom flow_pct + 1.hy#c.flow_pct
        lincom c.`p'#c.flow_pct
        lincom c.`p'#c.flow_pct + 1.hy#c.`p'#c.flow_pct

        * Compare return reversal at the SAME high positive flow in both groups.
        quietly summarize flow_pct if e(sample) & flow_pct > 0 & flow_pct < ., detail
        if r(N) > 0 {
            local q90 = r(p90)
            display as text "Common positive-flow p90 = " as result `q90'
            lincom `p' + `q90' * c.`p'#c.flow_pct
            lincom `p' + 1.hy#c.`p' + `q90' * (c.`p'#c.flow_pct + 1.hy#c.`p'#c.flow_pct)
            lincom 1.hy#c.`p' + `q90' * 1.hy#c.`p'#c.flow_pct
        }

        * STEP 5C. Additive Model 2: group differences in the overall flow slope.
        reghdfe `y' ib0.hy##(c.`p' c.flow_pct) ///
            L.ln_aum L.spread L.turnover vol21_lag if inlist(hy,0,1), ///
            absorb(etf_id session) vce(dkraay `bw')
        estimates store H2N`variant'`f'
        lincom flow_pct
        lincom flow_pct + 1.hy#c.flow_pct
        test 1.hy#c.flow_pct = 0
    }
}

* Daily heterogeneity tables for each return construction variant.
estimates table H1B21 H1B63 H1A21 H1A63, b(%9.4f) se(%9.4f) stats(N r2_within)
estimates table H2B5 H2B21 H2B63, b(%9.4f) se(%9.4f) stats(N r2_within)
estimates table H2A5 H2A21 H2A63, b(%9.4f) se(%9.4f) stats(N r2_within)
estimates table H2NB5 H2NB21 H2NB63 H2NA5 H2NA21 H2NA63, ///
    b(%9.4f) se(%9.4f) stats(N r2_within)

* END. No dataset is overwritten; original daily variables remain in memory.

* ===== REPORTED RETURN-REGRESSION ROBUSTNESS =====
* Source: EC207_Panel_Diagnostics.do, covariance and category-day checks.
* Reuse the exact Method A 21/21 estimation sample.
estimates restore M2AN21
gen byte paper_rq3_sample = e(sample)
reghdfe forward21_alt past21_alt flow_pct ///
    L.ln_aum L.spread L.turnover vol21_lag if paper_rq3_sample, ///
    absorb(etf_id session) vce(dkraay 64)
estimates store Paper_DK64
reghdfe forward21_alt past21_alt flow_pct ///
    L.ln_aum L.spread L.turnover vol21_lag if paper_rq3_sample, ///
    absorb(etf_id category_id#session) vce(dkraay 43)
estimates store Paper_CategoryDay

* Source: additional panel diagnostics.do, AUM-treatment robustness.
* The paper's appendix defines the first difference of log AUM.
preserve
xtset etf_id session
gen double paper_aum_growth = D.ln_aum
reghdfe flow_pct L.flow_pct past21_alt ///
    L.ln_aum L.paper_aum_growth L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 43)
gen byte paper_aum_sample1 = e(sample)
reghdfe flow_pct L.flow_pct past21_alt ///
    L.ln_aum L.spread L.turnover vol21_lag if paper_aum_sample1, ///
    absorb(etf_id session) vce(dkraay 43)
estimates store Paper_M1_AUM_Level
reghdfe flow_pct L.flow_pct past21_alt ///
    L.paper_aum_growth L.spread L.turnover vol21_lag if paper_aum_sample1, ///
    absorb(etf_id session) vce(dkraay 43)
estimates store Paper_M1_AUM_Growth
reghdfe flow_pct L.flow_pct past21_alt ///
    L.spread L.turnover vol21_lag if paper_aum_sample1, ///
    absorb(etf_id session) vce(dkraay 43)
estimates store Paper_M1_AUM_None

reghdfe forward21_alt past21_alt flow_pct ///
    L.ln_aum L.paper_aum_growth L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 43)
gen byte paper_aum_sample2 = e(sample)
reghdfe forward21_alt past21_alt flow_pct ///
    L.ln_aum L.spread L.turnover vol21_lag if paper_aum_sample2, ///
    absorb(etf_id session) vce(dkraay 43)
estimates store Paper_M2_AUM_Level
reghdfe forward21_alt past21_alt flow_pct ///
    L.paper_aum_growth L.spread L.turnover vol21_lag if paper_aum_sample2, ///
    absorb(etf_id session) vce(dkraay 43)
estimates store Paper_M2_AUM_Growth
reghdfe forward21_alt past21_alt flow_pct ///
    L.spread L.turnover vol21_lag if paper_aum_sample2, ///
    absorb(etf_id session) vce(dkraay 43)
estimates store Paper_M2_AUM_None
estimates table Paper_M1_AUM_Level Paper_M1_AUM_Growth Paper_M1_AUM_None, ///
    b(%10.5f) se(%10.5f) stats(N r2_within)
estimates table Paper_M2_AUM_Level Paper_M2_AUM_Growth Paper_M2_AUM_None, ///
    b(%10.5f) se(%10.5f) stats(N r2_within)
restore

* Export the coefficients and 95% normal intervals for Figures 1 and 3.
tempfile plot_rows
tempname plots
postfile `plots' str24 figure str16 model str16 variable double coefficient se ///
    using `plot_rows', replace
foreach item in "M1A21 past21_alt" "Model1 past21" "M1A63 past63_alt" "M1_63 past63" ///
    "M2AN5 flow_pct" "M2AN21 flow_pct" "M2AN63 flow_pct" {
    gettoken model variable : item
    estimates restore `model'
    local figure = cond(substr("`model'",1,2)=="M1", "return_chasing", "subsequent_returns")
    post `plots' ("`figure'") ("`model'") ("`variable'") (_b[`variable']) (_se[`variable'])
}
postclose `plots'
preserve
use `plot_rows', clear
export delimited using "output/stata/paper_figure_coefficients.csv", replace
gen byte plot_order = .
replace plot_order = 1 if model == "M1A21"
replace plot_order = 2 if model == "Model1"
replace plot_order = 3 if model == "M1A63"
replace plot_order = 4 if model == "M1_63"
replace plot_order = 1 if model == "M2AN5"
replace plot_order = 2 if model == "M2AN21"
replace plot_order = 3 if model == "M2AN63"
gen double ci_lo = coefficient - 1.96*se
gen double ci_hi = coefficient + 1.96*se
twoway (rcap ci_hi ci_lo plot_order if figure=="return_chasing", lcolor(black)) ///
    (scatter coefficient plot_order if figure=="return_chasing", mcolor(black)), ///
    xlabel(1 "21 A" 2 "21 B" 3 "63 A" 4 "63 B") ///
    xtitle("Past-return window and method") ytitle("Flow response") ///
    yline(0, lcolor(gs10)) legend(off) graphregion(color(white))
graph export "output/latex/figures/return_chasing.pdf", replace
twoway (rcap ci_hi ci_lo plot_order if figure=="subsequent_returns", lcolor(black)) ///
    (scatter coefficient plot_order if figure=="subsequent_returns", mcolor(black)), ///
    xlabel(1 "21/5" 2 "21/21" 3 "63/63") ///
    xtitle("Past/forward sessions") ytitle("Forward-return response") ///
    yline(0, lcolor(gs10)) legend(off) graphregion(color(white))
graph export "output/latex/figures/subsequent_performance.pdf", replace
restore

* Machine-readable Tables 2 and 5. The full weekly/monthly specifications
* are estimated above; Table 5 prints three selected daily horizons.
tempfile table2_rows table5_rows
tempname table2_post table5_post
postfile `table2_post' str12 method int horizon double past_b past_se lagflow_b lagflow_se ///
    long observations using `table2_rows', replace
foreach spec in "M1A21 A 21 past21_alt" "Model1 B 21 past21" ///
    "M1A63 A 63 past63_alt" "M1_63 B 63 past63" {
    gettoken model rest : spec
    gettoken method rest : rest
    gettoken horizon pastvar : rest
    estimates restore `model'
    post `table2_post' ("`method'") (`horizon') (_b[`pastvar']) (_se[`pastvar']) ///
        (_b[L.flow_pct]) (_se[L.flow_pct]) (e(N))
}
postclose `table2_post'
preserve
use `table2_rows', clear
export delimited using "output/stata/table2_return_chasing.csv", replace
restore

postfile `table5_post' int past_sessions forward_sessions double flow_b flow_se ///
    interaction_b interaction_se interaction_p long observations using `table5_rows', replace
foreach f in 5 21 63 {
    local h = cond(`f'==63,63,21)
    estimates restore M2AN`f'
    local fb = _b[flow_pct]
    local fs = _se[flow_pct]
    local n = e(N)
    estimates restore M2A`f'
    local pvar = cond(`f'==63,"past63_alt","past21_alt")
    local ib = _b[c.`pvar'#c.flow_pct]
    local is = _se[c.`pvar'#c.flow_pct]
    local ip = 2*ttail(e(df_r),abs(`ib'/`is'))
    post `table5_post' (`h') (`f') (`fb') (`fs') (`ib') (`is') (`ip') (`n')
}
postclose `table5_post'
preserve
use `table5_rows', clear
export delimited using "output/stata/table5_subsequent_returns.csv", replace
restore

* ===== DAILY IV AND FLOW PERSISTENCE =====
* RQ2 daily IV: t-2 flow instruments t-1 flow in current and forward
* flow regressions; controls end at t-3. The audit checks lag timing,
* larger HAC bandwidth, ETF clustering, and a nonoverlapping sample.
clear all
set more off
local specification "flow_outcomes"
local audit "audit"
local output "Model_2_IV/results_t3"
local flow_label flow_t
local outcomes future21
local fixed_effects session category_day
local instrument_lags 2
if "`specification'" == "lagged_flow" {
    local output "Model_2_IV/results_t3_lagged_flow"
    local flow_label flow_t_minus1
}
if inlist("`specification'", "flow_outcomes", "longer_instruments") {
    local output "Model_2_IV/results_t3_flow_outcomes"
    local flow_label flow_t_minus1
    local outcomes flow_now forward_flow21
}
if "`specification'" == "longer_instruments" {
    local output "Model_2_IV/results_longer_instruments"
    local fixed_effects category_day
    local instrument_lags 2 3 4
}
if "`audit'" == "audit" {
    assert "`specification'" == "flow_outcomes"
    local output "Model_2_IV/results_t3_flow_audit"
    local fixed_effects category_day
}
display "Endogenous regressor: `flow_label'"
display "Instrument lags, estimated separately: `instrument_lags'"
local cutoff = 3
local start = `cutoff' + 21
local first = `start' + 1
local data "FI_ETF_Daily_Trading_With_Volatility_HB.dta"
local base_controls past21 lag_turnover lag_spread volatility lag_log_aum

tempfile calendar
import delimited using "Model_2_IV/nyse_sessions.csv", varnames(1) clear
assert _N == 2723
gen int trade_date = daily(date, "YMD")
isid trade_date, sort
gen int session = _n
drop date
save `calendar'

use ticker trade_date new_category fund_leverage return_gross_pct aum fund_flow ///
    px_volume eqy_sh_out average_bid_ask_spread using "`data'", clear
assert _N == 3247074
isid ticker trade_date
merge m:1 trade_date using `calendar', keep(match) nogen
assert _N == 3128727
drop if fund_leverage == "Y"
assert _N == 3022530
egen int etf = group(ticker)
xtset etf session
by etf: assert _N == 2723

gen double prior_aum = L.aum if L.aum > 0 & L.aum < .
gen double flow = 100 * fund_flow / prior_aum
gen double turnover = px_volume / (1000000 * eqy_sh_out) if eqy_sh_out > 0
gen double spread = average_bid_ask_spread
gen double lag_log_aum = ln(L3.aum) if L3.aum > 0 & L3.aum < .
gen double ret = return_gross_pct/100 if return_gross_pct > -100

* Leave out the focal ETF. Count only peers with returns and positive prior AUM.
gen double reported_aum = cond(missing(ret), 0, prior_aum)
gen double weighted_ret = cond(missing(ret, prior_aum), 0, ret * prior_aum)
gen byte reported = !missing(ret, prior_aum)
bysort new_category session: egen double eligible_aum = total(prior_aum)
by new_category session: egen double covered_aum = total(reported_aum)
by new_category session: egen double weighted_total = total(weighted_ret)
by new_category session: egen int peer_count = total(reported)
gen double peer_aum = covered_aum - cond(missing(reported_aum), 0, reported_aum)
gen double eligible_peer_aum = eligible_aum - cond(missing(prior_aum), 0, prior_aum)
gen double peer = (weighted_total - weighted_ret) / peer_aum ///
    if new_category != "" & peer_count - reported >= 2 & eligible_peer_aum > 0 ///
    & peer_aum >= .99 * eligible_peer_aum
egen long category_day = group(new_category session) if new_category != ""
keep etf session trade_date ret peer flow turnover spread lag_log_aum category_day

* Count and sum valid log gross returns over complete trading-session windows.
sort etf session
foreach s in ret peer {
    by etf: gen double total_`s' = sum(ln(1 + `s'))
    by etf: gen int count_`s' = sum(!missing(`s'))
    by etf: gen double past_`s' = exp(total_`s'[_n-`cutoff'] - ///
        cond(_n == `first', 0, total_`s'[_n-`start'])) if _n >= `first' & ///
        count_`s'[_n-`cutoff'] - cond(_n == `first', 0, count_`s'[_n-`start']) == 21
    by etf: gen double fwd_`s' = exp(total_`s'[_n+21] - total_`s') ///
        if count_`s'[_n+21] - count_`s' == 21
}
gen double past21 = 100 * (past_ret - past_peer)
gen double future21 = 100 * (fwd_ret - fwd_peer)

* Trailing 21-session standard deviation of ETF returns through the cutoff.
by etf: gen double return_sum = sum(ret)
by etf: gen double return_ss = sum(ret^2)
by etf: gen double vol_sum = return_sum[_n-`cutoff'] - cond(_n == `first', 0, return_sum[_n-`start'])
by etf: gen double vol_ss = return_ss[_n-`cutoff'] - cond(_n == `first', 0, return_ss[_n-`start'])
by etf: gen double volatility = sqrt(max(0, (vol_ss-vol_sum^2/21)/20)) if ///
    _n >= `first' & count_ret[_n-`cutoff'] - cond(_n == `first', 0, count_ret[_n-`start']) == 21

foreach v in flow turnover spread past21 future21 {
    quietly _pctile `v', p(1 99)
    replace `v' = min(max(`v', r(r1)), r(r2)) if !missing(`v')
}

xtset etf session
gen double lag_turnover = L`cutoff'.turnover
gen double lag_spread = L`cutoff'.spread
local instruments
local all_controls
foreach lag of local instrument_lags {
    gen double flow_l`lag' = L`lag'.flow
    by etf: assert flow_l`lag' == flow[_n-`lag']
    local instruments `instruments' flow_l`lag'
    if `lag' == 2 {
        local controls_2 `base_controls'
    }
    else {
        * Shift the t-3 controls one session for t-4, and two for t-5.
        local shift = `lag' - 2
        foreach c of local base_controls {
            gen double `c'_l`lag' = L`shift'.`c'
            by etf: assert `c'_l`lag' == `c'[_n-`shift']
            local controls_`lag' `controls_`lag'' `c'_l`lag'
        }
    }
    local all_controls `all_controls' `controls_`lag''
}
if inlist("`specification'", "flow_outcomes", "longer_instruments") {
    gen double flow_now = flow
    * Sum the winsorized daily normalized flows from t+1 through t+21.
    * Require 21 observed flows. A reported zero is an observation.
    by etf: gen double cumulative_flow = sum(flow)
    by etf: gen int observed_flow = sum(!missing(flow))
    by etf: gen double forward_flow21 = cumulative_flow[_n+21] - cumulative_flow ///
        if observed_flow[_n+21] - observed_flow == 21
    if "`audit'" == "audit" {
        * Check the running-sum outcome against an explicit sum of the leads.
        gen double direct_sum = 0
        forvalues h = 1/21 {
            quietly replace direct_sum = direct_sum + F`h'.flow
        }
        assert missing(direct_sum) == missing(forward_flow21)
        assert abs(direct_sum - forward_flow21) < 1e-8 if !missing(direct_sum)
        by etf: assert flow_l2 == flow[_n-2]
        drop direct_sum
        display "Forward flow and instrument timing verified."
    }
}
if "`flow_label'" == "flow_t_minus1" {
    gen double flow_l1 = L.flow
    if "`audit'" == "audit" {
        by etf: assert flow_l1 == flow[_n-1]
    }
    drop flow
    rename flow_l1 flow
}
drop if missing(flow, category_day)
foreach v of varlist `instruments' `all_controls' `outcomes' {
    quietly drop if missing(`v')
}
keep etf session trade_date `outcomes' flow `instruments' `all_controls' category_day future21

* Remove singleton groups recursively so every row can contribute in both designs.
local removed = 1
while `removed' > 0 {
    bysort category_day: gen byte singleton_day = _N == 1
    bysort etf: gen byte singleton_etf = _N == 1
    quietly count if singleton_day | singleton_etf
    local removed = r(N)
    drop if singleton_day | singleton_etf
    drop singleton_day singleton_etf
}

* Matched IV-sample descriptive statistics for Table 1.
gen double volatility_pct = 100*volatility
tempfile summary_rows
tempname summary_post
postfile `summary_post' str28 variable double mean sd p25 median p75 long observations ///
    using `summary_rows', replace
foreach v in flow_now flow flow_l2 forward_flow21 past21 future21 ///
    lag_turnover lag_spread volatility_pct lag_log_aum {
    quietly summarize `v', detail
    post `summary_post' ("`v'") (r(mean)) (r(sd)) (r(p25)) ///
        (r(p50)) (r(p75)) (r(N))
}
postclose `summary_post'
quietly count
local table1_n = r(N)
quietly count if flow_now == 0
display "Table 1: percent with zero current flow = " %6.2f 100*r(N)/`table1_n'
preserve
use `summary_rows', clear
export delimited using "output/stata/table1_summary.csv", replace
restore

tempfile estimates
tempname results
postfile `results' byte instrument_lag control_lag str14 outcome str14 fixed_effects str14 model str14 regressor ///
    double coefficient se double p_value lower95 upper95 fs_F partial_R2 ar_lower95 ar_upper95 ///
    double se_hac126 long etf_days int etfs sessions using `estimates', replace

mata:
void ec207_score_hac(real scalar bandwidth)
{
    real matrix s, h, g, groups
    real colvector days
    real scalar lag
    days = st_data(., "session")
    groups = panelsetup(days, 1)
    s = J(max(days) - min(days) + 1, 3, 0)
    s[days[groups[,1]] :- min(days) :+ 1,.] = ///
        panelsum(st_data(., ("ols_score", "fs_score", "rf_score")), groups)
    h = quadcross(s, s)
    for (lag=1; lag<=bandwidth; lag++) {
        g = quadcross(s[|lag+1,1 \ rows(s),3|], s[|1,1 \ rows(s)-lag,3|])
        h = h + (1-lag/(bandwidth+1))*(g+g')
    }
    st_matrix("HAC", h)
}
end

foreach lag of local instrument_lags {
    local instrument flow_l`lag'
    local controls `controls_`lag''
    display "Instrument lag: `lag'. Controls end at lag " `lag'+1
    foreach outcome of local outcomes {
        display "Outcome: `outcome'"
        foreach day_fe of local fixed_effects {
            display "Fixed effects: ETF and `day_fe'"
            quietly ivregress 2sls `outcome' `controls' (flow = `instrument'), absorb(etf `day_fe')
            scalar b_iv = _b[flow]
            assert e(sample)
            quietly areg `outcome' flow `controls', absorb(etf `day_fe') noabsorbtest
            assert e(sample)
            scalar b_ols = _b[flow]
            quietly areg flow `instrument' `controls', absorb(etf `day_fe') noabsorbtest
            assert e(sample)
            scalar b_fs = _b[`instrument']
            quietly areg `outcome' `instrument' `controls', absorb(etf `day_fe') noabsorbtest
            assert e(sample)
            scalar b_rf = _b[`instrument']
            assert abs(b_iv - b_rf/b_fs) < 1e-8
            count
            scalar n_obs = r(N)
            egen byte etf_tag = tag(etf)
            count if etf_tag
            scalar n_etfs = r(N)
            egen byte session_tag = tag(session)
            count if session_tag
            scalar n_sessions = r(N)
            sum trade_date, meanonly
            display "Common sample: " %td r(min) " to " %td r(max) ", " n_obs ///
                " ETF-days, " n_etfs " ETFs, " n_sessions " sessions"

            * Partial out the controls and both fixed effects for the regression scores.
            foreach v in `outcome' flow `instrument' {
                quietly areg `v' `controls', absorb(etf `day_fe') noabsorbtest
                assert e(sample)
                local residual = cond("`v'" == "`outcome'", "r_outcome", ///
                    cond("`v'" == "`instrument'", "r_instrument", "r_flow"))
                predict double `residual', residuals
            }
            quietly corr r_flow r_instrument
            scalar partial_r2 = r(rho)^2
            gen double x2 = r_flow^2
            gen double z2 = r_instrument^2
            gen double zx = r_instrument*r_flow
            gen double ols_score = r_flow*(r_outcome - b_ols*r_flow)
            gen double fs_score = r_instrument*(r_flow - b_fs*r_instrument)
            gen double rf_score = r_instrument*(r_outcome - b_rf*r_instrument)

            * Driscoll-Kraay-style calendar-time score HAC. Bartlett, 22 nonzero lags.
            * Sum scores across ETFs before the time-series calculation. Empty sessions
            * contribute zero and retain their position on the trading-session calendar.
            sort session
            mata: ec207_score_hac(22)
            foreach v in x2 z2 zx {
                quietly summarize `v', meanonly
                scalar sum_`v' = r(sum)
            }
            scalar se_ols = sqrt(HAC[1,1])/sum_x2
            scalar se_fs = sqrt(HAC[2,2])/sum_z2
            scalar se_rf = sqrt(HAC[3,3])/sum_z2
            scalar se_iv = sqrt(HAC[3,3] + b_iv^2*HAC[2,2] - 2*b_iv*HAC[2,3])/abs(sum_zx)
            scalar fs_f = (b_fs/se_fs)^2

            * Invert the HAC test on the excluded instrument in y - beta*x.
            scalar critical = invnormal(.975)^2
            scalar var_fs = HAC[2,2]/sum_z2^2
            scalar var_rf = HAC[3,3]/sum_z2^2
            scalar cov_fs_rf = HAC[2,3]/sum_z2^2
            scalar ar_a = b_fs^2 - critical*var_fs
            scalar ar_b = -2*b_rf*b_fs + 2*critical*cov_fs_rf
            scalar ar_c = b_rf^2 - critical*var_rf
            scalar disc = ar_b^2 - 4*ar_a*ar_c
            display "95% Anderson-Rubin confidence set is where A*b^2+B*b+C <= 0."
            display "A=" ar_a " B=" ar_b " C=" ar_c
            scalar ar_lower = .
            scalar ar_upper = .
            if ar_a > 0 & disc >= 0 {
                scalar ar_lower = (-ar_b-sqrt(disc))/(2*ar_a)
                scalar ar_upper = (-ar_b+sqrt(disc))/(2*ar_a)
                display "95% Anderson-Rubin interval: [" ///
                    (-ar_b-sqrt(disc))/(2*ar_a) ", " (-ar_b+sqrt(disc))/(2*ar_a) "]"
            }
            display "Excluded instrument HAC F (one coefficient): " fs_f
            display "Excluded instrument partial R-squared: " partial_r2

            scalar se_hac126 = .
            if "`audit'" == "audit" | "`specification'" == "longer_instruments" {
                sort session
                mata: ec207_score_hac(126)
                scalar se_hac126 = sqrt(HAC[3,3] + b_iv^2*HAC[2,2] - 2*b_iv*HAC[2,3])/abs(sum_zx)
                display "126-lag HAC 2SLS SE=" se_hac126
            }

            if "`audit'" == "audit" {
                quietly ivregress 2sls `outcome' `controls' (flow = `instrument'), ///
                    absorb(etf `day_fe') vce(cluster etf)
                assert e(sample)
                assert abs(_b[flow] - b_iv) < 1e-8
                display "Native Stata ETF-clustered 2SLS coefficient=" _b[flow] " SE=" _se[flow]

                * Descriptive check for two-session persistence after controlling for one-session flow.
                quietly areg `outcome' flow `instrument' `controls', absorb(etf `day_fe') ///
                    noabsorbtest vce(cluster etf)
                assert e(sample)
                display "Conditional t-2 slope and ETF-clustered SE:"
                lincom `instrument'

                if "`outcome'" == "forward_flow21" {
                    * One fixed calendar phase gives non-overlapping forward windows.
                    quietly ivregress 2sls `outcome' `controls' (flow = `instrument') ///
                        if mod(session,21) == 0, absorb(etf `day_fe') vce(cluster etf)
                    display "Non-overlapping forward windows: N=" e(N) " coefficient=" _b[flow] " SE=" _se[flow]
                    quietly areg flow `instrument' `controls' if mod(session,21) == 0, ///
                        absorb(etf `day_fe') noabsorbtest vce(cluster etf)
                    test `instrument'
                }
            }

            foreach m in ols fs rf iv {
                local name = cond("`m'"=="ols", "OLS", cond("`m'"=="fs", "First stage", ///
                    cond("`m'"=="rf", "Reduced form", "2SLS")))
                local regressor = cond(inlist("`m'","fs","rf"), "flow_t_minus`lag'", "`flow_label'")
                post `results' (`lag') (`lag'+1) ("`outcome'") ("`day_fe'") ("`name'") ("`regressor'") (b_`m') (se_`m') ///
                    (exp(ln(2)+lnnormal(-abs(b_`m'/se_`m')))) (b_`m'-invnormal(.975)*se_`m') ///
                    (b_`m'+invnormal(.975)*se_`m') (cond("`m'"=="fs", fs_f, .)) ///
                    (cond("`m'"=="fs", partial_r2, .)) (cond("`m'"=="iv", ar_lower, .)) ///
                    (cond("`m'"=="iv", ar_upper, .)) ///
                    (cond("`m'"=="iv", se_hac126, .)) (n_obs) (n_etfs) (n_sessions)
            }
            drop etf_tag session_tag r_outcome r_flow r_instrument x2 z2 zx ///
                ols_score fs_score rf_score
        }
    }
}
postclose `results'
use `estimates', clear
format coefficient se p_value lower95 upper95 fs_F partial_R2 ar_lower95 ar_upper95 %10.6f
list instrument_lag outcome fixed_effects model coefficient se etf_days, noobs
export delimited using "`output'.csv", replace
copy "`output'.csv" "output/stata/table3_iv.csv", replace

* ===== WEEKLY, MONTHLY, QUARTERLY, ANNUAL FLOW PREDICTABILITY =====
* RQ2 across frequencies: t-3 flow predicts t-1 flow, with controls
* at t-4 and ETF plus category-by-period fixed effects. Annual data
* exclude partial 2026; the other frequencies use available periods.
clear all
set more off
local frequencies quarter month week year
local output "Model_2_IV/flow_first_stage_frequencies"
local output "output/stata/flow_first_stage_frequencies_all"

tempfile calendar estimates
import delimited using "Model_2_IV/nyse_sessions.csv", varnames(1) clear
assert _N == 2723
gen int trade_date = daily(date, "YMD")
isid trade_date, sort
gen int session = _n
drop date
save `calendar'

use ticker trade_date new_category fund_leverage return_gross_pct aum fund_flow ///
    px_volume eqy_sh_out average_bid_ask_spread ///
    using "FI_ETF_Daily_Trading_With_Volatility_HB.dta", clear
merge m:1 trade_date using `calendar', keep(match) nogen
drop if fund_leverage == "Y"
assert _N == 3022530
egen int etf = group(ticker)
egen int category = group(new_category)
xtset etf session
by etf: assert _N == 2723
gen double prior_aum = L.aum if L.aum > 0 & L.aum < .
gen double log_aum = ln(aum) if aum > 0 & aum < .
gen double turnover = px_volume / (1e6*eqy_sh_out) if eqy_sh_out > 0
gen double ret = return_gross_pct / 100 if return_gross_pct > -100
rename average_bid_ask_spread spread

* Match the daily analysis's leave-one-out benchmark and coverage rule.
gen byte reports_peer = !missing(ret, prior_aum)
gen double covered_aum = cond(reports_peer, prior_aum, 0)
gen double contribution = cond(reports_peer, ret*prior_aum, 0)
bysort category session: egen double aum_eligible = total(prior_aum)
by category session: egen double aum_covered = total(covered_aum)
by category session: egen double contribution_total = total(contribution)
by category session: egen int peer_count = total(reports_peer)
gen double eligible_peer = aum_eligible - cond(missing(prior_aum),0,prior_aum)
gen double covered_peer = aum_covered - covered_aum
gen double peer = (contribution_total - contribution) / covered_peer ///
    if !missing(category) & peer_count - reports_peer >= 2 & eligible_peer > 0 ///
    & covered_peer >= .99*eligible_peer
gen double log_ret = ln(1+ret)
gen double log_peer = ln(1+peer)
gen byte one = 1
keep etf category trade_date prior_aum log_aum fund_flow turnover spread ret log_ret log_peer one

tempname results
postfile `results' str9 frequency double slope double se double p ///
    double lower95 double upper95 double f double partial_r2 ///
    double two_way_se double two_way_p long observations int etfs periods ///
    str10 first_period str10 last_period using `estimates', replace

mata:
void stage_hac(real scalar bandwidth)
{
    real matrix groups
    real colvector periods, scores
    real scalar lag, n, covariance
    periods = st_data(., "period")
    groups = panelsetup(periods, 1)
    n = max(periods)-min(periods)+1
    scores = J(n,1,0)
    scores[periods[groups[,1]] :- min(periods) :+ 1] = ///
        panelsum(st_data(.,"stage_score"), groups)
    covariance = quadcross(scores,scores)
    for (lag=1; lag<=bandwidth; lag++) {
        covariance = covariance + 2*(1-lag/(bandwidth+1))* ///
            quadcross(scores[(lag+1)::n],scores[1::(n-lag)])
    }
    st_numscalar("stage_score_cov",covariance)
}
end

foreach frequency of local frequencies {
    preserve
    if "`frequency'" == "year" {
        gen int period = year(trade_date)
        * October 2026 is the end of the extract, so 2026 is incomplete.
        drop if period == 2026
        local period_origin = 2016
        local period_format %4.0f
        local bandwidth 1
    }
    if "`frequency'" == "quarter" {
        gen int period = qofd(trade_date)
        * The extract ends in October 2026, before the end of 2026 Q4.
        drop if period == tq(2026q4)
        local period_origin = tq(2016q1)
        local period_format %tq
        local bandwidth 2
    }
    if "`frequency'" == "month" {
        gen int period = mofd(trade_date)
        local period_origin = tm(2016m1)
        local period_format %tm
        local bandwidth 6
    }
    if "`frequency'" == "week" {
        * Monday-based exchange weeks, including normal market holidays.
        gen int monday = trade_date - mod(dow(trade_date)+6,7)
        gen int period = (monday-td(04jan2016))/7
        local period_origin = 0
        local period_format %tdCCYY-NN-DD
        local bandwidth 26
    }

    * All fund grids have the full exchange calendar. Preserve order for AUM.
    sort etf period trade_date
    collapse (sum) dollar_flow=fund_flow log_ret log_peer n_days=one ///
        (count) n_flow=fund_flow n_return=log_ret n_peer=log_peer ///
        (first) prior_aum (last) category log_aum ///
        (mean) turnover spread (sd) volatility=ret, by(etf period)
    xtset etf period
    assert period >= `period_origin'
    gen double flow = 100*dollar_flow/prior_aum if n_flow==n_days
    gen double relative_return = 100*(exp(log_ret)-exp(log_peer)) ///
        if n_return==n_days & n_peer==n_days

    foreach v in flow relative_return turnover spread {
        quietly _pctile `v', p(1 99)
        replace `v' = min(max(`v', r(r1)), r(r2)) if !missing(`v')
    }

    gen double excluded_flow = L2.flow
    by etf: assert excluded_flow == flow[_n-2]
    local controls
    foreach v in relative_return turnover spread volatility log_aum {
        gen double pre_`v' = L3.`v'
        local controls `controls' pre_`v'
    }
    keep if !missing(flow, excluded_flow, category, pre_relative_return, ///
        pre_turnover, pre_spread, pre_volatility, pre_log_aum)
    egen long category_period = group(category period)
    local dropped 1
    while `dropped' > 0 {
        bysort etf: gen byte lone_etf = _N==1
        bysort category_period: gen byte lone_category = _N==1
        quietly count if lone_etf | lone_category
        local dropped = r(N)
        quietly drop if lone_etf | lone_category
        drop lone_etf lone_category
    }

    display _newline "First stage by `frequency' (t-1 on t-3, controls at t-4)"
    quietly areg flow `controls', absorb(etf category_period) noabsorbtest
    assert e(sample)
    scalar rss_controls=e(rss)
    areg flow excluded_flow `controls', absorb(etf category_period) ///
        noabsorbtest vce(cluster etf period)
    assert e(sample)
    scalar first_stage_r2=1-e(rss)/rss_controls
    local n = e(N)
    quietly lincom excluded_flow
    scalar slope=r(estimate)
    scalar two_way_se=r(se)
    scalar two_way_p=r(p)
    quietly predict double stage_residual, residuals
    quietly areg excluded_flow `controls', absorb(etf category_period) noabsorbtest
    quietly predict double residual_instrument, residuals
    gen double instrument_sq=residual_instrument^2
    quietly summarize instrument_sq, meanonly
    scalar instrument_ss=r(sum)
    gen double stage_score=residual_instrument*stage_residual
    sort period
    mata: stage_hac(`bandwidth')
    scalar se=sqrt(stage_score_cov)/instrument_ss
    scalar first_stage_f=(slope/se)^2
    egen byte etf_tag=tag(etf)
    quietly count if etf_tag
    local etfs=r(N)
    egen byte period_tag=tag(period)
    quietly count if period_tag
    local periods=r(N)
    scalar p=2*ttail(`periods'-1,abs(slope/se))
    scalar lower=slope-invttail(`periods'-1,.025)*se
    scalar upper=slope+invttail(`periods'-1,.025)*se
    quietly summarize period, meanonly
    if "`frequency'" == "week" {
        local first : display `period_format' td(04jan2016)+7*r(min)
        local last : display `period_format' td(04jan2016)+7*r(max)
    }
    else {
        local first : display `period_format' r(min)
        local last : display `period_format' r(max)
    }
    post `results' ("`frequency'") (slope) (se) (p) (lower) (upper) ///
        (first_stage_f) (first_stage_r2) (two_way_se) (two_way_p) ///
        (`n') (`etfs') (`periods') (strtrim("`first'")) (strtrim("`last'"))
    restore
}
postclose `results'
use `estimates', clear
list, noobs
export delimited using "`output'.csv", replace
copy "`output'.csv" "output/stata/table4_flow_frequency.csv", replace

* Figure 2: coefficients and calendar-time HAC confidence intervals.
gen byte plot_order = .
replace plot_order = 1 if frequency == "week"
replace plot_order = 2 if frequency == "month"
replace plot_order = 3 if frequency == "quarter"
replace plot_order = 4 if frequency == "year"
twoway (rcap upper95 lower95 plot_order, lcolor(black)) ///
    (scatter slope plot_order, mcolor(black)), ///
    xlabel(1 "Weekly" 2 "Monthly" 3 "Quarterly" 4 "Annual") ///
    xtitle("Flow frequency") ytitle("Lagged-flow slope") ///
    yline(0, lcolor(gs10)) legend(off) graphregion(color(white))
graph export "output/latex/figures/flow_persistence_by_frequency.pdf", replace

log close
