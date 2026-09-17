# -------------------------------------------------------------------
# Get the numeric value of a parameter through the MathModDB API
# -------------------------------------------------------------------

using HTTP
using JSON3


# -------------------------------------------------------------------
# 1. Fetch entity data from the MathModDB Wikibase API
# -------------------------------------------------------------------

function fetch_entity(api_url::String, entity_id::String)
    response = HTTP.get(
        api_url;
        query = Dict(
            "action"    => "wbgetentities",
            "ids"       => entity_id,
            "props"     => "labels|claims",
            "languages" => "en",
            "format"    => "json",
        ),
    )

    response.status == 200 ||
        error("MathModDB API request failed: HTTP $(response.status)")

    return JSON3.read(String(response.body))
end


function fetch_entities(api_url::String, entity_ids::Vector{String})
    isempty(entity_ids) &&
        return JSON3.read("""{"entities":{}}""")

    response = HTTP.get(
        api_url;
        query = Dict(
            "action"    => "wbgetentities",
            "ids"       => join(unique(entity_ids), "|"),
            "props"     => "labels|claims",
            "languages" => "en",
            "format"    => "json",
        ),
    )

    response.status == 200 ||
        error("MathModDB API request failed: HTTP $(response.status)")

    return JSON3.read(String(response.body))
end


# -------------------------------------------------------------------
# 2. Extract an entity label
# -------------------------------------------------------------------

function extract_label(entity_json,
                        entity_id::String;
                        lang::String = "en")
    key = Symbol(entity_id)

    haskey(entity_json.entities, key) ||
        return "unknown"

    entity = entity_json.entities[key]

    haskey(entity, :missing) &&
        return "unknown"

    labels = get(entity, :labels, nothing)
    labels === nothing && return "unknown"

    language_key = Symbol(lang)

    if haskey(labels, language_key)
        return String(labels[language_key].value)
    elseif !isempty(labels)
        first_label = first(labels)[2]
        return String(first_label.value)
    else
        return "unknown"
    end
end


# -------------------------------------------------------------------
# 3. Extract an item QID from an item-valued snak
# -------------------------------------------------------------------

function item_qid_from_snak(snak)
    get(snak, :snaktype, nothing) == "value" ||
        return nothing

    get(snak, :datatype, nothing) == "wikibase-item" ||
        return nothing

    haskey(snak, :datavalue) ||
        return nothing

    value = get(snak.datavalue, :value, nothing)
    value === nothing && return nothing

    haskey(value, :id) ||
        return nothing

    return String(value.id)
end


# -------------------------------------------------------------------
# 4. Extract a numeric value from a qualifier snak
# -------------------------------------------------------------------

function numeric_value_from_snak(snak)
    get(snak, :snaktype, nothing) == "value" ||
        return nothing

    haskey(snak, :datavalue) ||
        return nothing

    value = get(snak.datavalue, :value, nothing)
    value === nothing && return nothing

    # Wikibase quantity values are usually objects with an `amount`
    # field, such as "+10.0" or "-3.5".
    if haskey(value, :amount)
        amount = String(value.amount)
        amount = replace(amount, '\u2212' => '-')
        amount = replace(amount, "+" => "")

        return tryparse(Float64, amount)
    end

    # Also support a plain string value.
    if value isa AbstractString
        normalized = replace(String(value), '\u2212' => '-')
        normalized = replace(normalized, "+" => "")

        return tryparse(Float64, normalized)
    end

    return nothing
end


# -------------------------------------------------------------------
# 5. Get the numeric value of one parameter quantity
#

# The search is performed on parent_qid
# -------------------------------------------------------------------

function get_parameter(
    API_URL::String, parameter_qid::String, parent_qid::String
)
    # Fetch the parent item and the requested quantity item.
    parent_json = fetch_entity(API_URL, parent_qid)
    parameter_json = fetch_entity(API_URL, parameter_qid)

    parameter_label =
        extract_label(parameter_json, parameter_qid; lang = "en")

    parent_key = Symbol(parent_qid)

    haskey(parent_json.entities, parent_key) ||
        error("Entity $parent_qid was not found")

    parent = parent_json.entities[parent_key]
    claims = get(parent, :claims, nothing)

    claims === nothing &&
        error("Item $parent_qid has no claims")

    # Find statements whose main value is parameter_qid.
    matching_statements = Any[]
    qualifier_ids = String[]

    for (_, statements) in pairs(claims)
        for statement in statements
            mainsnak = get(statement, :mainsnak, nothing)
            mainsnak === nothing && continue

            statement_qid = item_qid_from_snak(mainsnak)

            statement_qid == parameter_qid || continue

            push!(matching_statements, statement)

            qualifiers = get(statement, :qualifiers, nothing)
            qualifiers === nothing && continue

            for (qualifier_property, _) in pairs(qualifiers)
                push!(qualifier_ids, String(qualifier_property))
            end
        end
    end

    isempty(matching_statements) &&
        error(
            "No statement for quantity $parameter_qid ",
            "was found on item $parent_qid",
        )

    # Fetch labels of qualifier properties.
    qualifier_json =
        fetch_entities(API_URL, unique(qualifier_ids))

    qualifier_labels = Dict(
        qid => extract_label(qualifier_json, qid; lang = "en")
        for qid in unique(qualifier_ids)
    )

    # Inspect qualifiers of the matching statements.
    for statement in matching_statements
        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        has_parameter_role = false
        numeric_value = nothing

        for (qualifier_property_raw, qualifier_snaks) in pairs(qualifiers)
            qualifier_property = String(qualifier_property_raw)

            qualifier_label =
                get(
                    qualifier_labels,
                    qualifier_property,
                    qualifier_property,
                )

            # Find the qualifier:
            # object has role -> parameter
            if qualifier_label == "object has role"
                for snak in qualifier_snaks
                    role_qid = item_qid_from_snak(snak)
                    role_qid === nothing && continue

                    role_json = fetch_entity(API_URL, role_qid)
                    role_label =
                        extract_label(role_json, role_qid; lang = "en")

                    if role_label == "parameter"
                        has_parameter_role = true
                        break
                    end
                end
            end

            # Find the qualifier:
            # numeric value -> number
            if qualifier_label == "numeric value"
                for snak in qualifier_snaks
                    value = numeric_value_from_snak(snak)

                    if value !== nothing
                        numeric_value = value
                        break
                    end
                end
            end
        end

        if has_parameter_role && numeric_value !== nothing
            println(
                "Extracted numeric value of ",
                parameter_label,
                " from ",
                parent_qid,
                ": ",
                numeric_value,
				"\n"
            )

            return numeric_value, parameter_label 
        end
    end

    error(
        "Could not find a numeric value for parameter ",
        parameter_qid,
        " with role \"parameter\" on item ",
        parent_qid,
    )
end