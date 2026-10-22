# =======================================================
# SPARQL helper shared by run_all_ana.jl and run_all_ivp.jl:
# run a query at the MaRDI query service and return the
# computational tasks it finds.
# =======================================================
using HTTP
using JSON3

sparql_endpoint() = "http://query.portal.mardi4nfdi.de/sparql"

# ------------------------------------------------------------
# Run the SPARQL query and return a Vector of
# (qid, label) for every distinct computational task found,
# in the order they first appear. task_key and label_key are the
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

    return tasks
end
