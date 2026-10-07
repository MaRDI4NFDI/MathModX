using HTTP
using JSON3

const query_api = "https://query.portal.mardi4nfdi.de/sparql"

const computational_tasks_with_analytical_solutions_query = """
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

# Fetches a URL with curl in a separate OS process, so a stalled DNS lookup
# or dropped connection can always be killed after the deadline.
function curl_get_json_hard_timeout(url::String, seconds::Real)
    out = IOBuffer()
    err = IOBuffer()
    curl_seconds = max(1, Int(round(seconds)))

    cmd = `curl -sS --connect-timeout $curl_seconds --max-time $curl_seconds $url`

    proc = try
        run(pipeline(cmd, stdout = out, stderr = err); wait = false)
    catch e
        return (:error, nothing, "could not start curl: $(e)")
    end

    deadline = time() + seconds + 5
    while process_running(proc) && time() < deadline
        sleep(0.25)
    end

    if process_running(proc)
        try
            kill(proc)
        catch
        end
        return (:timeout, nothing, nothing)
    end

    if proc.exitcode != 0
        return (:error, nothing, String(take!(err)))
    end

    body_str = String(take!(out))

    parsed = try
        JSON3.read(body_str)
    catch e
        return (:error, nothing, "could not parse curl's response as JSON: $(e)")
    end

    return (:ok, parsed, nothing)
end

function get_computational_tasks_with_analytical_solutions(
    query_api::String = query_api,
    query::String = computational_tasks_with_analytical_solutions_query;
    timeout_seconds::Real = 60
)
    url = query_api * "?query=" * HTTP.escapeuri(query) * "&format=json"

    status, body, err = curl_get_json_hard_timeout(url, timeout_seconds)

    if status == :timeout
        @error string(
            "SPARQL query to ", query_api, " timed out after ", timeout_seconds,
            "s -- curl got no response in time."
        )
        return NamedTuple[]
    elseif status == :error
        @error "SPARQL query failed" reason = err
        return NamedTuple[]
    end

    results  = get(body, :results, nothing)
    bindings = results === nothing ? nothing : get(results, :bindings, nothing)
    bindings === nothing && return NamedTuple[]

    tasks = NamedTuple[]
    seen  = Set{String}()

    for binding in bindings
        task = get(binding, :computational_task, nothing)
        task === nothing && continue

        uri = get(task, :value, nothing)
        uri === nothing && continue

        m = match(r"Q[0-9]+$", uri)
        m === nothing && continue
        qid = String(m.match)

        qid in seen && continue
        push!(seen, qid)

        label_field = get(binding, :computational_taskLabel, nothing)
        label = label_field === nothing ? qid : String(get(label_field, :value, qid))

        push!(tasks, (qid = qid, label = label))
    end

    return tasks
end
