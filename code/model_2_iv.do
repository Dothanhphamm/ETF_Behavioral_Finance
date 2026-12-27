* Run from EC207_ETF_Work in StataNow 19.5.
* Reconstruct the presentation's daily, 21-by-21, Method A model.
clear all
set more off
capture log close
log using "Model_2_IV/results.log", text replace
local data "FI_ETF_Daily_Trading_With_Volatility_HB.dta"
local controls past21 lag_turnover lag_spread volatility lag_log_aum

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
gen double lag_log_aum = ln(prior_aum)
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
keep etf session trade_date ret peer flow turnover spread lag_log_aum

* Count and sum valid log gross returns over complete trading-session windows.
sort etf session
foreach s in ret peer {
    by etf: gen double total_`s' = sum(ln(1 + `s'))
    by etf: gen int count_`s' = sum(!missing(`s'))
    by etf: gen double past_`s' = exp(total_`s'[_n-1] - ///
        cond(_n == 22, 0, total_`s'[_n-22])) if _n >= 22 & ///
        count_`s'[_n-1] - cond(_n == 22, 0, count_`s'[_n-22]) == 21
    by etf: gen double fwd_`s' = exp(total_`s'[_n+21] - total_`s') ///
        if count_`s'[_n+21] - count_`s' == 21
}
gen double past21 = 100 * (past_ret - past_peer)
gen double future21 = 100 * (fwd_ret - fwd_peer)

* Trailing 21-session standard deviation of ETF returns, through t-1.
by etf: gen double return_sum = sum(ret)
by etf: gen double return_ss = sum(ret^2)
by etf: gen double vol_sum = return_sum[_n-1] - cond(_n == 22, 0, return_sum[_n-22])
by etf: gen double vol_ss = return_ss[_n-1] - cond(_n == 22, 0, return_ss[_n-22])
by etf: gen double volatility = sqrt(max(0, (vol_ss-vol_sum^2/21)/20)) if ///
    _n >= 22 & count_ret[_n-1] - cond(_n == 22, 0, count_ret[_n-22]) == 21

foreach v in flow turnover spread past21 future21 {
    quietly _pctile `v', p(1 99)
    replace `v' = min(max(`v', r(r1)), r(r2)) if !missing(`v')
}

xtset etf session
gen double lag_turnover = L.turnover
gen double lag_spread = L.spread
gen double flow_l2 = L2.flow
gen byte ols_available = !missing(future21, flow, past21, lag_turnover, lag_spread, volatility, lag_log_aum)
count if ols_available
quietly areg future21 flow `controls' if ols_available, absorb(etf session) noabsorbtest
display "Reconstructed OLS before requiring the IV: N=" e(N) " coefficient=" _b[flow]
keep if ols_available & !missing(flow_l2)
keep etf session trade_date future21 flow flow_l2 `controls'

quietly ivregress 2sls future21 `controls' (flow = flow_l2), absorb(etf session)
scalar b_iv = _b[flow]
keep if e(sample)
quietly areg future21 flow `controls', absorb(etf session) noabsorbtest
assert e(sample)
scalar b_ols = _b[flow]
quietly areg flow flow_l2 `controls', absorb(etf session) noabsorbtest
assert e(sample)
scalar b_fs = _b[flow_l2]
quietly areg future21 flow_l2 `controls', absorb(etf session) noabsorbtest
assert e(sample)
scalar b_rf = _b[flow_l2]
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
foreach v in future21 flow flow_l2 {
    quietly areg `v' `controls', absorb(etf session) noabsorbtest
    assert e(sample)
    predict double r_`v', residuals
}
quietly corr r_flow r_flow_l2
scalar partial_r2 = r(rho)^2
gen double x2 = r_flow^2
gen double z2 = r_flow_l2^2
gen double zx = r_flow_l2*r_flow
gen double ols_score = r_flow*(r_future21 - b_ols*r_flow)
gen double fs_score = r_flow_l2*(r_flow - b_fs*r_flow_l2)
gen double rf_score = r_flow_l2*(r_future21 - b_rf*r_flow_l2)

* Driscoll-Kraay-style calendar-time score HAC. Bartlett, 22 nonzero lags.
* Sum scores across ETFs before the time-series calculation. Empty sessions
* contribute zero and retain their position on the trading-session calendar.
collapse (sum) x2 z2 zx ols_score fs_score rf_score, by(session)
tsset session
tsfill
foreach v in x2 z2 zx ols_score fs_score rf_score {
    replace `v' = 0 if missing(`v')
}
mata:
s = st_data(., ("ols_score", "fs_score", "rf_score"))
h = quadcross(s, s)
for (lag=1; lag<=22; lag++) {
    g = quadcross(s[|lag+1,1 \ rows(s),3|], s[|1,1 \ rows(s)-lag,3|])
    h = h + (1-lag/23)*(g+g')
}
st_matrix("HAC", h)
end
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
if ar_a > 0 & disc >= 0 {
    display "95% Anderson-Rubin interval: [" ///
        (-ar_b-sqrt(disc))/(2*ar_a) ", " (-ar_b+sqrt(disc))/(2*ar_a) "]"
}
display "Excluded instrument HAC F (one coefficient): " fs_f
display "Excluded instrument partial R-squared: " partial_r2

clear
set obs 4
gen str14 model = ""
gen str14 regressor = ""
gen double coefficient = .
gen double se = .
local row = 0
foreach m in ols fs rf iv {
    local ++row
    replace model = "`m'" in `row'
    replace regressor = cond(inlist("`m'","fs","rf"), "flow_t_minus2", "flow_t") in `row'
    replace coefficient = b_`m' in `row'
    replace se = se_`m' in `row'
}
replace model = "OLS" in 1
replace model = "First stage" in 2
replace model = "Reduced form" in 3
replace model = "2SLS" in 4
gen double p_value = 2*normal(-abs(coefficient/se))
gen double lower95 = coefficient - invnormal(.975)*se
gen double upper95 = coefficient + invnormal(.975)*se
gen long etf_days = n_obs
gen int etfs = n_etfs
gen int sessions = n_sessions
format coefficient se p_value lower95 upper95 %10.6f
list, noobs
export delimited using "Model_2_IV/results.csv", replace
log close
