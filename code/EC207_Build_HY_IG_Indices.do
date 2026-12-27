/**************************************************************************
 EC207: Daily lagged-AUM-weighted IG and HY fixed-income ETF return indices
 Run from the folder containing the input .dta, or edit INPUT below.
 No price-based returns, winsorization, or zero-return imputation.
**************************************************************************/
version 16.0
clear all
set more off

local INPUT "FI_ETF_Daily_Trading_With_Volatility_HB.dta"
local OUTDIR "."
local AUMVAR aum             // REQUIRED: enter verified numeric daily AUM field
local MINCOVERAGE 0.99       // minimum observed-return share of prior AUM
local MINFUNDS 2             // minimum number of reporting constituents
local CALENDAR "EC207_NYSE_Trading_Calendar_2016_2026.dta"          // optional verified .dta with unique trade_date sessions

use "`INPUT'", clear
confirm string variable ticker
confirm string variable hb_rating_class_focus
confirm numeric variable trade_date
confirm numeric variable return_gross_pct

* Stop for schema confirmation rather than guessing an asset field.
if "`AUMVAR'" == "" {
    describe
    capture noisily ds *asset* *aum* *AUM* *ASSET*
    display as error "Set AUMVAR at the top to the verified daily fund AUM field."
    display as error "Check currency, units, timing and fund/share-class definition."
    exit 198
}
confirm numeric variable `AUMVAR'
describe ticker trade_date hb_rating_class_focus return_gross_pct `AUMVAR'
codebook `AUMVAR', compact
summarize `AUMVAR', detail

local fmt : format trade_date
if substr("`fmt'",1,3)=="%tc" {
    gen double date_daily = dofc(trade_date)
    drop trade_date
    rename date_daily trade_date
}
format trade_date %td
assert !missing(trade_date)
assert trade_date == floor(trade_date)
replace ticker = upper(strtrim(ticker))
assert ticker != ""
isid ticker trade_date
keep if inrange(trade_date,td(01jan2016),td(31dec2026))
drop if inlist(dow(trade_date),0,6)

* Audit rating categories; snapshot classifications are not historical ratings.
tab hb_rating_class_focus, missing
gen byte rating = .
replace rating = 1 if strtrim(hb_rating_class_focus)=="Investment Grade"
replace rating = 2 if strtrim(hb_rating_class_focus)=="Speculative Grade/High Yield"
label define ratinglbl 1 "IG" 2 "HY"
label values rating ratinglbl

* Check extreme returns, invalid assets, and availability by rating.
count if abs(return_gross_pct)>10 & !missing(return_gross_pct) & !missing(rating)
count if `AUMVAR'<=0 & !missing(`AUMVAR') & !missing(rating)
tabstat return_gross_pct `AUMVAR' if !missing(rating), by(rating) stat(n mean sd min max)

* Build a COMMON session sequence before filtering individual funds.
* Without a supplied exchange calendar this is only the observed weekday
* calendar, which can include holidays or omit an entire missing session.
tempfile calendar raw returns holdings agg
save `raw'
preserve
    if "`CALENDAR'" != "" {
        use "`CALENDAR'", clear
        keep trade_date
        isid trade_date
        keep if inrange(trade_date,td(01jan2016),td(31dec2026))
    }
    else {
        keep trade_date
        duplicates drop
        display as error "WARNING: observed weekday calendar, not verified exchange sessions."
    }
    sort trade_date
    gen long session = _n
    format trade_date %td
    quietly summarize session, meanonly
    local LAST = r(max)
    save `calendar'
restore
merge m:1 trade_date using `calendar', keep(match) nogen

* Current returns are kept separately, including missing values.
* This ensures a fund disappearing from today's data is counted as missing,
* rather than silently removed from yesterday's portfolio.
preserve
    keep ticker session return_gross_pct
    rename return_gross_pct fund_return
    save `returns'
restore

* Eligibility and weights are determined from the previous session's record.
* No carry-forward across missing AUM days. New funds enter only after a
* positive observed AUM and eligible classification on the prior session.
keep if !missing(rating)
keep ticker session rating `AUMVAR'
rename `AUMVAR' lag_aum
keep if lag_aum>0 & !missing(lag_aum)
replace session = session+1
keep if session<=`LAST'
merge 1:1 ticker session using `returns', keep(master match) nogen

* Prior-day eligible assets are the coverage denominator. For dates meeting
* coverage threshold, explicitly renormalize over reporting constituents.
* Both weighting methods use exactly the same reporting funds.
gen byte reported = !missing(fund_return)
gen double reported_aum = cond(reported,lag_aum,0)
bysort rating session: egen double total_aum = total(lag_aum)
bysort rating session: egen double covered_aum = total(reported_aum)
bysort rating session: gen long n_eligible = _N
bysort rating session: egen long n_reporting = total(reported)
gen double weight = lag_aum/covered_aum if reported & covered_aum>0
gen double contribution = weight*fund_return if reported
gen double weight_sq = weight^2
gen double coverage = covered_aum/total_aum
bysort rating session: egen double weight_sum = total(weight)
assert abs(weight_sum-1)<1e-8 if n_reporting>0

* Concentration of the actual reporting portfolio.
gsort rating session -reported -weight ticker
by rating session: gen long fund_rank = _n
gen double top3part = cond(reported & fund_rank<=3,weight,0)
gen double hygpart = cond(reported & inlist(ticker,"HYG","HYG US EQUITY"),weight,0)
gen double lqdpart = cond(reported & inlist(ticker,"LQD","LQD US EQUITY"),weight,0)

* Optional constituent-level audit for reproducing the weights.
preserve
    merge m:1 session using `calendar', keep(match) nogen
    save "`OUTDIR'/EC207_Index_Constituent_Weights.dta", replace
restore

collapse (sum) ret_aw=contribution hhi=weight_sq top3=top3part ///
    hyg_weight=hygpart lqd_weight=lqdpart ///
    (mean) ret_ew=fund_return ///
    (max) max_weight=weight ///
    (first) n_eligible n_reporting total_aum covered_aum coverage, by(rating session)
gen double effective_n = 1/hhi if hhi>0
save `agg'

* Explicitly retain dates where either rating group has no eligible funds.
use `calendar', clear
expand 2
bysort session: gen byte rating = _n
label define ratinglbl 1 "IG" 2 "HY", replace
label values rating ratinglbl
merge 1:1 rating session using `agg', assert(master match) nogen
replace n_eligible=0 if missing(n_eligible)
replace n_reporting=0 if missing(n_reporting)
gen byte valid_day = !missing(coverage) & coverage>=`MINCOVERAGE' & n_reporting>=`MINFUNDS'
replace ret_aw=. if !valid_day
replace ret_ew=. if !valid_day
label var ret_aw "Lagged AUM-weighted Bloomberg gross return (original units)"
label var ret_ew "Equal-weighted Bloomberg gross return (original units)"
label var coverage "Share of eligible lagged AUM with observed return"
label var session "Common session sequence; retain gaps in time-series models"
label var valid_day "Passes coverage and minimum reporting count rules"
format trade_date %td
sort rating session
isid rating session
bysort session: egen byte common_valid = min(valid_day)
label var common_valid "Both IG and HY have valid returns"

tab rating valid_day, missing
tabstat n_eligible n_reporting coverage max_weight top3 effective_n hyg_weight lqd_weight if valid_day, by(rating) stat(n mean p50 min max)
tabstat ret_aw ret_ew if common_valid, by(rating) stat(n mean sd min max)

* Save full audit calendar, not just successful observations.
save "`OUTDIR'/EC207_HY_IG_Indices_Long.dta", replace
export delimited using "`OUTDIR'/EC207_HY_IG_Indices_Long.csv", replace
foreach group in IG HY {
    preserve
    if "`group'"=="IG" keep if rating==1
    else keep if rating==2
    sort session
    tsset session
    save "`OUTDIR'/EC207_`group'_Index.dta", replace
    export delimited using "`OUTDIR'/EC207_`group'_Index.csv", replace
    restore
}

* Wide file for direct comparisons. Missing values remain explicit.
keep trade_date session rating ret_aw ret_ew valid_day common_valid
reshape wide ret_aw ret_ew valid_day, i(session) j(rating)
rename (ret_aw1 ret_aw2 ret_ew1 ret_ew2 valid_day1 valid_day2) ///
       (ret_aw_ig ret_aw_hy ret_ew_ig ret_ew_hy valid_ig valid_hy)
sort session
tsset session
save "`OUTDIR'/EC207_HY_IG_Indices_Wide.dta", replace
export delimited using "`OUTDIR'/EC207_HY_IG_Indices_Wide.csv", replace

twoway (line ret_aw_ig trade_date, cmissing(n)) ///
       (line ret_aw_hy trade_date, cmissing(n)), ///
       title("Daily asset-weighted bond ETF returns") ///
       ytitle("Bloomberg gross return (original units)") xtitle("Date") ///
       legend(order(1 "Investment grade" 2 "High yield"))
graph export "`OUTDIR'/EC207_HY_IG_Daily_Returns.png", replace width(2000)

* Do not chain base-100 levels until the Bloomberg return units and
* missing-session policy are verified. No GARCH estimation in this file.
