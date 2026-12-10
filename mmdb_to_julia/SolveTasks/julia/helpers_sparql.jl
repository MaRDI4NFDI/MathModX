# =======================================================
# SPARQL helper shared by run_all_ana.jl and run_all_ivp.jl:
# run a query at the MaRDI query service and return the
# computational tasks it finds, and run a solver for each of them.
# =======================================================
using HTTP
using JSON3

sparql_endpoint() = "http://query.portal.mardi4nfdi.de/sparql"

# ------------------------------------------------------------
# Run the SPARQL query and return a Vector of
# (qid, label) for every distinct computational task found,
# sorted by ascending QID number (so Q99 comes before Q100). task_key and label_key are the
# names of the query variables holding the task and its label
# (e.g. :ComputationalTask and :ComputationalTaskLabel).
# ------------------------------------------------------------
function find_tasks_by_query(
    query::String,
    task_key::Symbol,
    label_key::Symbol;
    endpoint::String = sparql_endpoint()
)
    url = endpoint * "?query=" * HTTP.escapeuri(query)

    response = HTTP.get(
        url;
        headers = ["Accept" => "application/sparql-results+json"]
    )
    body = JSON3.read(String(response.body))

    bindings = body[:results][:bindings]

    tasks = NamedTuple{(:qid, :label),Tuple{String,String}}[]
    seen = Set{String}()

    for b in bindings
        uri = String(b[task_key][:value])
        m = match(r"Q[0-9]+$", uri)
        m === nothing && continue
        qid = m.match

        qid in seen && continue
        push!(seen, qid)

        label = haskey(b, label_key) ?
            String(b[label_key][:value]) : qid

        push!(tasks, (qid = qid, label = label))
    end

    # ascending QID: the numeric part, not the text ("Q99" < "Q100")
    sort!(tasks; by = t -> parse(Int, t.qid[2:end]))

    return tasks
end

# ------------------------------------------------------------
# Run `solver(qid)` for every task found, continuing past
# individual failures. `what` completes the sentences
# "Found N computational task(s) <what>:".
# Curve plots do not pause themselves: this loop pauses after
# each task that showed one (curve_plots_shown, helpers_plot.jl).
# ------------------------------------------------------------
function run_all_tasks(solver, tasks, what::String)
    if isempty(tasks)
        println("No computational tasks ", what, " were found.")
        return
    end

    println("Found ", length(tasks), " computational task(s) ", what, ":")
    for t in tasks
        println("  ", qid_text(t.qid), ": ", t.label)
    end
    println()

    for (i, t) in enumerate(tasks)
        println(repeat("=", 60))
        println("Task $i/", length(tasks), ": ", t.label, " (", qid_text(t.qid), ")")
        println(repeat("=", 60))
        try
            solver(t.qid)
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
