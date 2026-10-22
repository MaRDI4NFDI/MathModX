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

using HTTP
using JSON3

include("solve_ana.jl")

const SPARQL_ENDPOINT = "http://query.portal.mardi4nfdi.de/sparql"

const SPARQL_QUERY = """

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
# Run the SPARQL query and return a Vector of
# (qid, label) for every distinct computational task found,
# in the order they first appear.
# ------------------------------------------------------------
function find_tasks_with_analytical_solutions(; endpoint::String = SPARQL_ENDPOINT)
    url = endpoint * "?query=" * HTTP.escapeuri(SPARQL_QUERY)

    response = HTTP.get(
        url;
        headers = ["Accept" => "application/sparql-results+json"]
    )
    body = JSON3.read(String(response.body))

    bindings = body[:results][:bindings]

    tasks = NamedTuple{(:qid, :label),Tuple{String,String}}[]
    seen = Set{String}()

    for b in bindings
        uri = String(b[:computational_task][:value])
        m = match(r"Q[0-9]+$", uri)
        m === nothing && continue
        qid = m.match

        qid in seen && continue
        push!(seen, qid)

        label = haskey(b, :computational_taskLabel) ?
            String(b[:computational_taskLabel][:value]) : qid

        push!(tasks, (qid = qid, label = label))
    end

    return tasks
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
        println("  ", t.qid, ": ", t.label)
    end
    println()

    for (i, t) in enumerate(tasks)
        println(repeat("=", 60))
        println("Task $i/", length(tasks), ": ", t.label, " (", t.qid, ")")
        println(repeat("=", 60))
        try
            solve_ana(t.qid)
            # curve plots do not pause themselves: pause here
            if curve_plots_shown > 0
                println(i == length(tasks) ? "Press [ENTER] to finish" : "Press [ENTER] to continue")
                readline()
            end
        catch err
            println("ERROR while running ", t.qid, ": ", err)
        end
        println()
    end
end

run_all_analytical_solutions()
nothing
