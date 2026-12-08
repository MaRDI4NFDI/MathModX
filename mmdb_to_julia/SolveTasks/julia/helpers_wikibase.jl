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
# Raise a clear error if the API responded with an error object, e.g.
# {"error": {"code": "...", "info": "..."}} instead of {"entities": {...}}.
# ============================================================================

function check_api_error(body, url::String)
    err = get(body, :error, nothing)
    err === nothing && return nothing

    code = get(err, :code, "unknown")
    info = get(err, :info, "")

    error("MathModDB API returned an error (code=$(code)): $(info)\nRequest URL: $(url)")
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
    check_api_error(body, url)

    entities = get(body, :entities, nothing)

    if entities === nothing
        error("Unexpected response for QID \"$(qid)\": no \"entities\" field. " *
              "Raw response: $(body)\nRequest URL: $(url)")
    end

    entity = get(entities, Symbol(qid), nothing)

    if entity === nothing
        error("QID \"$(qid)\" not found in the API response. " *
              "Check that it is a valid, existing QID on the portal.\nRequest URL: $(url)")
    end

    if haskey(entity, :missing)
        error("QID \"$(qid)\" does not exist on the portal (API returned \"missing\").\n" *
              "Request URL: $(url)")
    end

    return entity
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
        check_api_error(body, url)

        entities = get(body, :entities, nothing)

        if entities === nothing
            error("Unexpected response while fetching labels for $(id_string): " *
                  "no \"entities\" field. Raw response: $(body)\nRequest URL: $(url)")
        end

        for id in id_list
            entity = get(entities, Symbol(id), nothing)
            entity === nothing && continue

            if haskey(entity, :missing)
                labels[id] = id
                continue
            end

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
# Find statements carrying the qualifier
#
#     object has role (P560) -> role_qid
#
# e.g. role_qid = "Q6480299" (input). Roles and properties are identified
# by their IDs, never by their labels, so renaming a label on the portal
# cannot break the lookup.
#
# Returns (statements = [...]) or nothing if there is no such statement.
# ============================================================================

function statements_with_role(entity; role_qid::String)
    claims = get(entity, :claims, nothing)
    claims === nothing && return nothing

    matching_statements = Any[]

    for (_, statements) in pairs(claims)
        for statement in statements
            qualifiers = get(statement, :qualifiers, nothing)
            qualifiers === nothing && continue

            role_qualifiers = get(qualifiers, :P560, nothing)   # object has role
            role_qualifiers === nothing && continue

            any(entity_qid(q) == role_qid for q in role_qualifiers) || continue
            push!(matching_statements, statement)
        end
    end

    isempty(matching_statements) && return nothing

    return (statements = matching_statements,)
end



# ============================================================================
# Console output: a QID as a light-blue hyperlink to its page on the portal
# (OSC 8 terminal hyperlink; plain QID if the output has no color support),
# and a red section header that contains a QID.
# ============================================================================

function qid_text(qid)
    qid = string(qid)
    get(stdout, :color, false) || return qid
    url = "https://portal.mardi4nfdi.de/entity/" * qid
    return string("\e[94m", "\e]8;;", url, "\e\\", qid, "\e]8;;\e\\", "\e[0m")
end

# prints  <prefix><QID><suffix>  with prefix/suffix in red and the QID in light blue
function print_header(prefix::String, qid::String, suffix::String)
    printstyled(prefix; color = :red)
    print(qid_text(qid))
    printstyled(suffix, "\n"; color = :red)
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
# Get the first string/LaTeX value of a given property (by PID) on an entity,
# e.g. property_pid = "P989" (defining formula)
# ============================================================================

function get_string_claim(entity; property_pid::String)
    claims = get(entity, :claims, nothing)
    claims === nothing && return nothing

    statements = get(claims, Symbol(property_pid), nothing)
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
# Get ALL string/LaTeX values of a given property (by PID) on an entity
# ============================================================================

function get_string_claims(entity; property_pid::String)
    claims = get(entity, :claims, nothing)
    claims === nothing && return String[]

    statements = get(claims, Symbol(property_pid), nothing)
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


# ============================================================================
# Extract the entity QID of a qualifier (given by its PID) on one statement,
# e.g. qualifier_pid = "P984" (symbol represents)
# ============================================================================

function statement_qualifier_entity(statement; qualifier_pid::String)
    qualifiers = get(statement, :qualifiers, nothing)
    qualifiers === nothing && return nothing

    for snak in get(qualifiers, Symbol(qualifier_pid), [])
        qid = entity_qid(snak)
        qid === nothing || return qid
    end

    return nothing
end


# ============================================================================
# Get ALL string/LaTeX values of a given property (by PID) on an entity,
# together with, for each one, the entity QID + label referenced by a
# qualifier (by PID) on that same statement.
#
# e.g. property_pid = "P983" (in defining formula): every LaTeX symbol,
# together with what it represents (qualifier_pid = "P984", symbol represents).
#
# Returns a Vector of (symbol, represents_qid, represents_label) -- the
# latter two are `nothing` if that statement has no such qualifier. (Only
# the displayed label is fetched by ID; matching never uses labels.)
# ============================================================================

function get_string_claims_with_qualifier_entity(
    api::String,
    entity;
    property_pid::String,
    qualifier_pid::String,
    lang::String = "en"
)
    claims = get(entity, :claims, nothing)
    claims === nothing && return NamedTuple[]

    statements = get(claims, Symbol(property_pid), nothing)
    statements === nothing && return NamedTuple[]

    raw = Tuple{String,Union{String,Nothing}}[]

    for statement in statements
        mainsnak = get(statement, :mainsnak, nothing)
        mainsnak === nothing && continue

        value = string_value(mainsnak)
        value === nothing && continue

        represents_qid = statement_qualifier_entity(
            statement;
            qualifier_pid = qualifier_pid
        )

        push!(raw, (value, represents_qid))
    end

    isempty(raw) && return NamedTuple[]

    represents_qids = unique(String[q for (_, q) in raw if q !== nothing])
    represents_labels = wb_get_labels(api, represents_qids; lang = lang)

    return [
        (
            symbol = sym,
            represents_qid = rqid,
            represents_label = rqid === nothing ?
                nothing : get(represents_labels, rqid, rqid)
        )
        for (sym, rqid) in raw
    ]
end

# =======================================================
# Generic readers for the items of a task that carry a given role
# ("object has role" = role_qid). Used by get_formulas.jl and
# get_parameters.jl.
# =======================================================

# Unique QIDs of the items having the role `role_qid` in the task entity.
function role_object_qids(entity; role_qid::String)
    result = statements_with_role(entity; role_qid = role_qid)
    result === nothing && return String[], String[], Any[]
    qids = String[]
    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing || push!(qids, object_qid)
    end
    return unique(qids), qids, result.statements
end

# Items with a LaTeX "defining formula" (P989) and its symbols
# ("in defining formula" P983, each with "symbol represents" P984):
# analytical solutions, constraints, governing equations, initial
# conditions. Returns (label, qid, formula, symbols) per item.
function get_role_formulas(api::String, qid::String; role_qid::String, lang::String = "en")
    entity = wb_get_entity_claims(api, qid)
    object_qids, _, _ = role_object_qids(entity; role_qid = role_qid)
    isempty(object_qids) && return NamedTuple[]

    labels = wb_get_labels(api, object_qids; lang = lang)

    return [
        begin
            item = wb_get_entity_claims(api, object_qid)

            formula = get_string_claim(
                item;
                property_pid = "P989"   # defining formula
            )

            symbols = get_string_claims_with_qualifier_entity(
                api,
                item;
                property_pid = "P983",    # in defining formula
                qualifier_pid = "P984",   # symbol represents
                lang = lang
            )

            (
                label = get(labels, object_qid, object_qid),
                qid = object_qid,
                formula = formula,
                symbols = symbols
            )
        end
        for object_qid in object_qids
    ]
end

# Items with numeric values ("numeric value" P1566 qualifiers of the
# role statement): parameters and constants. EVERY value is collected,
# so an item can carry several (e.g. to sweep a parameter).
# Returns (label, qid, values) per item.
function get_role_values(api::String, qid::String; role_qid::String, lang::String = "en")
    entity = wb_get_entity_claims(api, qid)
    object_qids, _, statements = role_object_qids(entity; role_qid = role_qid)
    isempty(object_qids) && return NamedTuple[]

    values_by_qid = Dict{String,Vector{Float64}}()
    for statement in statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        for qualifier in get(qualifiers, :P1566, [])
            value = quantity_amount(qualifier)
            value === nothing && continue
            push!(get!(values_by_qid, object_qid, Float64[]), value)
        end
    end

    labels = wb_get_labels(api, object_qids; lang = lang)

    return [
        (
            label = get(labels, object_qid, object_qid),
            qid = object_qid,
            values = sort(get(values_by_qid, object_qid, Float64[]))   # ascending
        )
        for object_qid in object_qids
    ]
end

# "numeric value" (P1566) statements of an item itself (not of a role
# qualifier): used as a fallback for constants whose value is missing in
# the definition of the computational task.
function get_item_values(api::String, item_qid::String)
    entity = wb_get_entity_claims(api, item_qid)
    claims = get(entity, :claims, nothing)
    claims === nothing && return Float64[]
    statements = get(claims, :P1566, nothing)
    statements === nothing && return Float64[]
    values = Float64[]
    for statement in statements
        mainsnak = get(statement, :mainsnak, nothing)
        mainsnak === nothing && continue
        value = quantity_amount(mainsnak)
        value === nothing || push!(values, value)
    end
    return values
end
