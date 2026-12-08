# =======================================================
# MathModX = Making MathMod eXecutable (making the computational tasks of MathModDB executable)
# Find every computational task in MathModDB corresponding
# to an initial value problem (via the MaRDI SPARQL query 
# service), then run solve_ivp(...) for each one in turn.
#
# Note: solve_ivp() shows curve plots; this script pauses with
# "Press [ENTER] to continue/finish" after each task, so running it still
# requires pressing Enter through the plots in turn.
# =======================================================

include("helpers_sparql.jl")
include("solve_ivp.jl")

const SPARQL_QUERY_IVP = """

# Thanks to Aurela Shehu (WIAS)
SELECT DISTINCT ?ComputationalTaskLabel ?ComputationalTask
WHERE {
  ?ComputationalTask wdt:P1495 wd:Q6534265 ;
        wdt:P1869 wd:Q6825527 .

  SERVICE wikibase:label { bd:serviceParam wikibase:language "[AUTO_LANGUAGE],en". }
}
ORDER BY ?ComputationalTaskLabel
"""

run_all_tasks(
    solve_ivp,
    find_tasks_by_query(SPARQL_QUERY_IVP, :ComputationalTask, :ComputationalTaskLabel),
    "corresponding to an initial value problem"
)
nothing
