* Run from EC207_ETF_Work in StataNow 19.5.
* Daily 21-by-21 Method A sensitivity with controls through t-3.
* Mirrors model_2_iv.do and adds a matched category-by-session comparison.
* Pass lagged_flow to instrument t-1 flow instead of t flow.
* Pass flow_outcomes for current and forward flow outcomes with t-1 flow instrumented.
* Pass flow_outcomes audit to check timing, inference, and residual lag dependence.
* Pass longer_instruments for a matched t-2, t-3, and t-4 comparison.
clear all
set more off
capture log close
args specification audit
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
log using "`output'.log", text replace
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
keep etf session trade_date `outcomes' flow `instruments' `all_controls' category_day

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
log close
