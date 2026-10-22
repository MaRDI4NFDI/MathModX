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

using HTTP
using JSON3

include("solve_ivp.jl")

const SPARQL_ENDPOINT_IVP = "http://query.portal.mardi4nfdi.de/sparql"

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
# Run the SPARQL query and return a Vector of
# (qid, label) for every distinct computational task found,
# in the order they first appear.
# ------------------------------------------------------------
function find_ivp_tasks(; endpoint::String = SPARQL_ENDPOINT_IVP)
    url = endpoint * "?query=" * HTTP.escapeuri(SPARQL_QUERY_IVP)

    response = HTTP.get(
        url;
        headers = ["Accept" => "application/sparql-results+json"]
    )
    body = JSON3.read(String(response.body))

    bindings = body[:results][:bindings]

    tasks = NamedTuple{(:qid, :label),Tuple{String,String}}[]
    seen = Set{String}()

    for b in bindings
        uri = String(b[:ComputationalTask][:value])
        m = match(r"Q[0-9]+$", uri)
        m === nothing && continue
        qid = m.match

        qid in seen && continue
        push!(seen, qid)

        label = haskey(b, :ComputationalTaskLabel) ?
            String(b[:ComputationalTaskLabel][:value]) : qid

        push!(tasks, (qid = qid, label = label))
    end

    return tasks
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
        println("  ", t.qid, ": ", t.label)
    end
    println()

    for (i, t) in enumerate(tasks)
        println(repeat("=", 60))
        println("Task $i/", length(tasks), ": ", t.label, " (", t.qid, ")")
        println(repeat("=", 60))
        try
            solve_ivp(t.qid)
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

run_all_ivp_tasks()
nothing
