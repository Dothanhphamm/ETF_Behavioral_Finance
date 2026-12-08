**************************************************************************
* EC207 RETURN CHASING: EXTENSIONS (STEPS 2 THROUGH 5)
* Self-contained: reruns the cleaned baseline, then adds four extensions.
* Existing input files/paths unchanged. Separate log protects baseline log.
* Run the entire do-file, not isolated lines containing local macros.
**************************************************************************
clear all
set more off
capture log close

* Original Mac paths; Windows lab path from the latest run log.
if "`c(os)'" == "Windows" {
    cd "C:\Users\malmah01\OneDrive - Tufts\Thesis 2025-2026\207 test ideas\Return Chasing"
    use "FI_ETF_Daily_Trading_With_Volatility_HB.dta", clear
}
else {
    cd "/Users/moathalmahasneh/Library/CloudStorage/OneDrive-Tufts/Thesis 2025-2026/207 test ideas/Return Chasing"
    use "/Users/moathalmahasneh/Library/CloudStorage/OneDrive-Tufts/Thesis 2025-2026/207 test ideas/Return Chasing/FI_ETF_Daily_Trading_With_Volatility_HB.dta", clear
}
log using "Return_Chasing_extensions.log", text replace

**************************************************************************
* STEP 0. REPRODUCE CLEANED DAILY BASELINE (REFERENCE SPECIFICATIONS)
* This section is retained from Baseline_cleaned.do.
**************************************************************************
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

use "EC207_HY_IG_Indices_Wide.dta", clear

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

********* Construcing Fund flows and controls*****************
************************************************************** 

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

*********** 4. Construct category-level return benchmarks****************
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


**************** 5. Construct past and forward returns************** 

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


************* 6. Construct trailing realized volatility*********** 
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

	
************************ 7. Model 1 — Return chasing and flow persistence**********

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


*************** 8. Model 2 — Return reversal following inflows*************** 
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




********** Construct 21-day and 63-day forward returns********* 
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

*************2. Construct 63-day past performance********************* 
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




*******3. Model 1 — Quarterly return chasing************ 

reghdfe flow_pct L.flow_pct past63 ///
    L.ln_aum L.spread L.turnover vol21_lag, ///
    absorb(etf_id session) vce(dkraay 64)

estimates store M1_63


***********4. Model 2 — Monthly and quarterly return reversals******** 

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


**************************************************************************
* STEP 2. WINSORIZE COMPOUNDED RETURNS INSTEAD OF DAILY RETURNS
**************************************************************************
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

**************************************************************************
* STEP 3. MODEL 2 WITHOUT THE INTERACTION TERM
**************************************************************************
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

**************************************************************************
* STEP 4. WEEKLY AND MONTHLY PANEL REGRESSIONS
**************************************************************************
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

**************************************************************************
* STEP 5. IG/HY HETEROGENEITY AND FORMAL WALD TESTS (DAILY PANEL)
**************************************************************************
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

**************************************************************************
* END. No dataset is overwritten; original daily variables remain in memory.
**************************************************************************
log close
