# =======================================================
# Find every computational task in MathModDB that has an
# analytical (=exact) solution (via the MaRDI SPARQL query 
# service), then run solve_ana(...) for each one in turn.
#
# Note: solve_ana() pauses with "Press [ENTER] to continue/finish"
# after each heat map; for curve plots this script pauses after
# each task instead, so running it still requires pressing Enter
# through the plots in turn.
# =======================================================

include("helpers_sparql.jl")
include("solve_ana.jl")

const SPARQL_QUERY_ANA = """

# Thanks to Aurela Shehu (WIAS)
SELECT DISTINCT ?computational_taskLabel ?computational_task ?analytical_solutionLabel ?analytical_solution
WHERE {
  ?computational_task wdt:P31 wd:Q6534247 ;
        wdt:P1495 wd:Q6534265 .

  ?computational_task p:P1560 ?stmt .
  ?stmt ps:P1560 ?analytical_solution ;
        ?qualProp wd:Q6775641 .

  FILTER(REGEX(STR(?qualProp), "^https://portal\\\\.mardi4nfdi\\\\.de/prop/qualifier/P[0-9]+\$"))

  OPTIONAL { ?computational_task rdfs:label ?computational_taskLabel . FILTER(LANG(?computational_taskLabel) = "en") }
  OPTIONAL { ?analytical_solution rdfs:label ?analytical_solutionLabel . FILTER(LANG(?analytical_solutionLabel) = "en") }
}
ORDER BY ?computational_taskLabel
"""

# ------------------------------------------------------------
# (qid, label) of every computational task with an analytical solution
# ------------------------------------------------------------
function find_tasks_with_analytical_solutions()
    return find_tasks_by_query(SPARQL_QUERY_ANA, :computational_task, :computational_taskLabel)
end

# ------------------------------------------------------------
# Run solve_ana(...) for every task found, continuing past
# individual failures.
# ------------------------------------------------------------
function run_all_analytical_solutions()
    tasks = find_tasks_with_analytical_solutions()

    if isempty(tasks)
        println("No computational tasks with an analytical solution were found.")
        return
    end

    println("Found ", length(tasks), " computational task(s) with an analytical solution:")
    for t in tasks
        println("  ", qid_text(t.qid), ": ", t.label)
    end
    println()

    for (i, t) in enumerate(tasks)
        println(repeat("=", 60))
        println("Task $i/", length(tasks), ": ", t.label, " (", qid_text(t.qid), ")")
        println(repeat("=", 60))
        try
            solve_ana(t.qid)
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

run_all_analytical_solutions()
nothing
