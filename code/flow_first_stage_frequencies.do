* Run from EC207_ETF_Work. t-3 flow predicts t-1 flow at each calendar frequency.
* Use s=t-1 as the row date: F(s) on F(s-2), with controls at s-3.
* Pass year to run the annual specification separately.
clear all
set more off
capture log close
args requested_frequency
local frequencies quarter month week
local output "Model_2_IV/flow_first_stage_frequencies"
if "`requested_frequency'" == "year" {
    local frequencies year
    local output "Model_2_IV/flow_first_stage_annual"
}
log using "`output'_results.log", text replace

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
    if "`requested_frequency'" != "year" {
        preserve
    }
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
    if "`requested_frequency'" != "year" {
        restore
    }
}
postclose `results'
use `estimates', clear
list, noobs
export delimited using "`output'.csv", replace
log close
