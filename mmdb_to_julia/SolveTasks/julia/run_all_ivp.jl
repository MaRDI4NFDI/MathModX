# =======================================================
# Find every computational task in MathModDB corresponding
# to an initial value problem (via the MaRDI SPARQL query 
# service), then run solve_ivp(...) for each one in turn.
#
# Note: solve_ivp() pauses with "Press [ENTER] to continue/finish"
# after each heat map; for curve plots this script pauses after
# each task instead, so running it still requires pressing Enter
# through the plots in turn.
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

# ------------------------------------------------------------
# (qid, label) of every computational task corresponding to an IVP
# ------------------------------------------------------------
function find_ivp_tasks()
    return find_tasks_by_query(SPARQL_QUERY_IVP, :ComputationalTask, :ComputationalTaskLabel)
end

# ------------------------------------------------------------
# Run solve_ivp(...) for every task found, continuing past
# individual failures.
# ------------------------------------------------------------
function run_all_ivp_tasks()
    tasks = find_ivp_tasks()

    if isempty(tasks)
        println("No computational tasks corresponding to an initial value problem were found.")
        return
    end

    println("Found ", length(tasks), " computational task(s) corresponding to an initial value problem:")
    for t in tasks
        println("  ", qid_text(t.qid), ": ", t.label)
    end
    println()

    for (i, t) in enumerate(tasks)
        println(repeat("=", 60))
        println("Task $i/", length(tasks), ": ", t.label, " (", qid_text(t.qid), ")")
        println(repeat("=", 60))
        try
            solve_ivp(t.qid)
            # curve plots do not pause themselves: pause here
            if curve_plots_shown > 0
                println(i == length(tasks) ? "Press [ENTER] to finish" : "Press [ENTER] to continue")
                readline()
            end
        catch err
            println("ERROR while running ", qid_text(t.qid), ": ", err)
        end
        println()
    end
end

run_all_ivp_tasks()
nothing
