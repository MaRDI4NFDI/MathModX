using HTTP
using JSON3

# ============================================================================
# HTTP GET with retry/backoff for transient failures (e.g. 503, 429,
# connection resets). Honours a Retry-After header (seconds) when present,
# otherwise falls back to exponential backoff.
# ============================================================================

function http_get_json(
    url::String;
    max_retries::Int = 5,
    base_delay::Float64 = 2.0
)
    attempt = 0

    while true
        attempt += 1

        try
            response = HTTP.get(
                url;
                status_exception = true,
                retry = false
            )
            return JSON3.read(String(response.body))

        catch err
            retriable = false
            wait_seconds = base_delay * 2.0^(attempt - 1)

            if err isa HTTP.Exceptions.StatusError
                status = err.status

                if status == 503 || status == 429 || status >= 500
                    retriable = true

                    headers = err.response.headers
                    idx = findfirst(
                        h -> lowercase(h[1]) == "retry-after",
                        headers
                    )

                    if idx !== nothing
                        parsed = tryparse(Float64, headers[idx][2])
                        parsed === nothing || (wait_seconds = parsed)
                    end
                end

            elseif err isa HTTP.Exceptions.ConnectError ||
                   err isa HTTP.Exceptions.TimeoutError ||
                   err isa Base.IOError

                retriable = true
            end

            if !retriable || attempt > max_retries
                rethrow(err)
            end

            @warn "Request failed, retrying" url attempt wait_seconds exception = err
            sleep(wait_seconds)
        end
    end
end


# ============================================================================
# Fetch one entity's claims
# ============================================================================

function wb_get_entity_claims(api::String, qid::String)
    url = api *
          "?action=wbgetentities" *
          "&ids=$(qid)" *
          "&props=claims" *
          "&format=json"

    body = http_get_json(url)

    entities = body[:entities]
    return entities[Symbol(qid)]
end


# ============================================================================
# Fetch labels for entities or properties
# ============================================================================

function wb_get_labels(
    api::String,
    ids::Vector{String};
    lang::String = "en"
)
    labels = Dict{String,String}()

    isempty(ids) && return labels

    for chunk in Iterators.partition(ids, 50)
        id_list = collect(chunk)
        id_string = join(id_list, "|")

        url = api *
              "?action=wbgetentities" *
              "&ids=$(id_string)" *
              "&props=labels" *
              "&languages=$(lang)" *
              "&format=json"

        body = http_get_json(url)

        for id in id_list
            entity = get(body[:entities], Symbol(id), nothing)
            entity === nothing && continue

            entity_labels = get(entity, :labels, nothing)

            if entity_labels !== nothing &&
               haskey(entity_labels, Symbol(lang))

                labels[id] = String(
                    entity_labels[Symbol(lang)][:value]
                )
            else
                labels[id] = id
            end
        end
    end

    return labels
end


# ============================================================================
# Extract an entity QID from a Wikibase snak
# ============================================================================

function entity_qid(snak)
    get(snak, :snaktype, nothing) == "value" || return nothing

    datavalue = get(snak, :datavalue, nothing)
    datavalue === nothing && return nothing

    get(datavalue, :type, nothing) == "wikibase-entityid" ||
        return nothing

    value = get(datavalue, :value, nothing)
    value === nothing && return nothing

    id = get(value, :id, nothing)
    id === nothing && return nothing

    return String(id)
end


# ============================================================================
# Extract a quantity amount
# ============================================================================

function quantity_amount(snak)
    get(snak, :snaktype, nothing) == "value" || return nothing

    datavalue = get(snak, :datavalue, nothing)
    datavalue === nothing && return nothing

    get(datavalue, :type, nothing) == "quantity" ||
        return nothing

    value = get(datavalue, :value, nothing)
    value === nothing && return nothing

    amount = get(value, :amount, nothing)
    amount === nothing && return nothing

    try
        return parse(Float64, String(amount))
    catch
        return nothing
    end
end


# ============================================================================
# Extract quantity lower and upper bounds
# ============================================================================

function quantity_bounds(snak)
    amount = quantity_amount(snak)
    amount === nothing && return nothing

    value = snak[:datavalue][:value]

    lower = haskey(value, :lowerBound) ?
        parse(Float64, String(value[:lowerBound])) :
        amount

    upper = haskey(value, :upperBound) ?
        parse(Float64, String(value[:upperBound])) :
        amount

    return (lower, upper)
end


# ============================================================================
# Find statements with:
#
#     object has role -> role_label
#
# Returns:
#
#     statements, qualifier_labels, role_pid
# ============================================================================

function statements_with_role(
    api::String,
    entity;
    role_label::String,
    lang::String = "en"
)
    claims = get(entity, :claims, nothing)
    claims === nothing && return nothing

    # Collect qualifier property IDs
    qualifier_pids = Set{String}()

    for (_, statements) in pairs(claims)
        for statement in statements
            qualifiers = get(statement, :qualifiers, nothing)
            qualifiers === nothing && continue

            for pid in keys(qualifiers)
                push!(qualifier_pids, String(pid))
            end
        end
    end

    isempty(qualifier_pids) && return nothing

    # Resolve qualifier property labels
    qualifier_labels = wb_get_labels(
        api,
        collect(qualifier_pids);
        lang = lang
    )

    role_pid = nothing

    for (pid, label) in qualifier_labels
        if lowercase(strip(label)) == "object has role"
            role_pid = pid
            break
        end
    end

    role_pid === nothing && return nothing

    role_pid_symbol = Symbol(role_pid)

    # Collect possible role QIDs
    candidate_role_qids = Set{String}()

    for (_, statements) in pairs(claims)
        for statement in statements
            qualifiers = get(statement, :qualifiers, nothing)
            qualifiers === nothing && continue

            role_qualifiers = get(
                qualifiers,
                role_pid_symbol,
                nothing
            )

            role_qualifiers === nothing && continue

            for qualifier in role_qualifiers
                role_qid = entity_qid(qualifier)
                role_qid === nothing || push!(
                    candidate_role_qids,
                    role_qid
                )
            end
        end
    end

    isempty(candidate_role_qids) && return nothing

    candidate_labels = wb_get_labels(
        api,
        collect(candidate_role_qids);
        lang = lang
    )

    target_role_qid = nothing

    for (candidate_qid, label) in candidate_labels
        if lowercase(strip(label)) == lowercase(strip(role_label))
            target_role_qid = candidate_qid
            break
        end
    end

    target_role_qid === nothing && return nothing

    # Filter matching statements
    matching_statements = Any[]

    for (_, statements) in pairs(claims)
        for statement in statements
            qualifiers = get(statement, :qualifiers, nothing)
            qualifiers === nothing && continue

            role_qualifiers = get(
                qualifiers,
                role_pid_symbol,
                nothing
            )

            role_qualifiers === nothing && continue

            matches = any(
                entity_qid(q) == target_role_qid
                for q in role_qualifiers
            )

            matches || continue
            push!(matching_statements, statement)
        end
    end

    return (
        statements = matching_statements,
        qualifier_labels = qualifier_labels,
        role_pid = role_pid
    )
end


# ============================================================================
# Return the main object QID of a statement
# ============================================================================

function statement_object_qid(statement)
    mainsnak = get(statement, :mainsnak, nothing)
    mainsnak === nothing && return nothing

    return entity_qid(mainsnak)
end


# ============================================================================
# Extract a plain string (or "math"/LaTeX) value from a snak
# ============================================================================

function string_value(snak)
    get(snak, :snaktype, nothing) == "value" || return nothing

    datavalue = get(snak, :datavalue, nothing)
    datavalue === nothing && return nothing

    get(datavalue, :type, nothing) == "string" || return nothing

    value = get(datavalue, :value, nothing)
    value === nothing && return nothing

    return String(value)
end


# ============================================================================
# Find a top-level property PID on an entity by its (exact, case-insensitive)
# label -- e.g. property_label = "defining formula"
# ============================================================================

function find_property_pid(
    api::String,
    entity;
    property_label::String,
    lang::String = "en"
)
    claims = get(entity, :claims, nothing)
    claims === nothing && return nothing

    property_pids = String.(keys(claims))
    isempty(property_pids) && return nothing

    property_labels = wb_get_labels(api, property_pids; lang = lang)

    for (pid, label) in property_labels
        if lowercase(strip(label)) == lowercase(strip(property_label))
            return pid
        end
    end

    return nothing
end


# ============================================================================
# Get the first string/LaTeX value of a given property on an entity
# (resolved by property label, not a hardcoded PID)
# ============================================================================

function get_string_claim(
    api::String,
    entity;
    property_label::String,
    lang::String = "en"
)
    pid = find_property_pid(
        api,
        entity;
        property_label = property_label,
        lang = lang
    )
    pid === nothing && return nothing

    claims = entity.claims
    statements = get(claims, Symbol(pid), nothing)
    statements === nothing && return nothing

    for statement in statements
        mainsnak = get(statement, :mainsnak, nothing)
        mainsnak === nothing && continue

        value = string_value(mainsnak)
        value === nothing || return value
    end

    return nothing
end


# ============================================================================
# Get ALL string/LaTeX values of a given property on an entity
# (resolved by property label, not a hardcoded PID) -- e.g. every statement
# under "in defining formula" (one per symbol)
# ============================================================================

function get_string_claims(
    api::String,
    entity;
    property_label::String,
    lang::String = "en"
)
    pid = find_property_pid(
        api,
        entity;
        property_label = property_label,
        lang = lang
    )
    pid === nothing && return String[]

    claims = entity.claims
    statements = get(claims, Symbol(pid), nothing)
    statements === nothing && return String[]

    values = String[]

    for statement in statements
        mainsnak = get(statement, :mainsnak, nothing)
        mainsnak === nothing && continue

        value = string_value(mainsnak)
        value === nothing || push!(values, value)
    end

    return values
end