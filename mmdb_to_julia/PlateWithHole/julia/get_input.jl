#----------------------------------------------------------------------
# Get the two or three numeric values of an input for a
# computational task: minimum value, maximum value, (number of values)
#
# The search is performed on the items referenced by a parent entity
# (parent_qid). We look for a referenced
# item whose label matches `input`, then read its quantity claims.
#----------------------------------------------------------------------
using HTTP
using JSON3

function get_input(API_URL::String, input::String, parent_qid::String)

# --------------------------------------------------------
# 1. Query the Wikibase API for one or more entities at once
#    (ids can be a single QID or several joined with "|")
# --------------------------------------------------------
function fetch_entities(api_url::String, ids::String)
    resp = HTTP.get(api_url; query = Dict(
        "action" => "wbgetentities",
        "ids"    => ids,
        "format" => "json",
    ))
    return JSON3.read(String(resp.body))
end

# -------------------------------------------------------------------
# 2a. Extract an entity's label (default: English, with fallback)
# -------------------------------------------------------------------
function extract_label(entity_json, entity_id::String; lang::String = "en")
    labels = entity_json.entities[Symbol(entity_id)].labels
    if haskey(labels, Symbol(lang))
        return String(labels[Symbol(lang)].value)
    elseif !isempty(labels)
        # fallback: just take the first available language
        first_label = first(labels)[2]
        return String(first_label.value)
    else
        return "unknown"
    end
end

# -------------------------------------------------------------------
# 2b. Collect all items referenced via "wikibase-item" claims on an
#     entity, i.e. the target QIDs of its statements.
# -------------------------------------------------------------------
function referenced_items(entity_json, entity_id::String)
    claims = entity_json.entities[Symbol(entity_id)].claims
    ids = String[]

    for (prop, statements) in pairs(claims)
        for stmt in statements
            mainsnak = stmt.mainsnak
            if get(mainsnak, :datatype, nothing) == "wikibase-item" &&
               get(mainsnak, :snaktype, nothing) == "value"
                push!(ids, String(mainsnak.datavalue.value.id))
            end
        end
    end
    return unique(ids)
end

# -------------------------------------------------------------------
# 2c. Extract all "quantity"-datatype claims (property_id => value)
#     Note: the amount is a signed string, e.g. "+10.0" or "\u22124",
#     so we normalize the Unicode minus sign before parsing.
# -------------------------------------------------------------------
function extract_quantity_claims(
    entity_json,
    parent_qid::String,
    input_qid::String,
)
    claims = entity_json.entities[Symbol(parent_qid)].claims
    values = Pair{String,Float64}[]  # qualifier_property_id => value

    for (_, statements) in pairs(claims)
        for stmt in statements
            mainsnak = stmt.mainsnak

            # Find the statement whose main value is the requested input QID.
            if get(mainsnak, :datatype, nothing) != "wikibase-item" ||
               get(mainsnak, :snaktype, nothing) != "value"
                continue
            end

            referenced_qid =
                String(mainsnak.datavalue.value.id)

            referenced_qid == input_qid || continue

            # The numeric values are qualifiers of this statement.
            qualifiers = get(stmt, :qualifiers, nothing)
            qualifiers === nothing && continue

            for (qualifier_property, qualifier_snaks) in pairs(qualifiers)
                for qualifier_snak in qualifier_snaks
                    if get(qualifier_snak, :datatype, nothing) == "quantity" &&
                       get(qualifier_snak, :snaktype, nothing) == "value"

                        amount =
                            qualifier_snak.datavalue.value.amount

                        normalized =
                            replace(String(amount), '\u2212' => '-')

                        value = tryparse(Float64, normalized)

                        if value !== nothing
                            push!(
                                values,
                                String(qualifier_property) => value,
                            )
                        end
                    end
                end
            end
        end
    end

    return values
end

# ------------------------------------------------------------------
# 3. Find the input item: fetch the parent, collect the QIDs it
#    references, batch-fetch all of them, and match by label.
# ------------------------------------------------------------------
parent_json = fetch_entities(API_URL, parent_qid)
candidate_ids = referenced_items(parent_json, parent_qid)

isempty(candidate_ids) && error("No wikibase-item claims found on parent $parent_qid — inspect parent_json manually.")

candidates_json = fetch_entities(API_URL, join(candidate_ids, "|"))

input_qid = nothing
if occursin(r"^Q\d+$", input)
    # `input` is already a QID — use it directly if it's among the
    # parent's referenced items, otherwise fetch it fresh.
    if input in candidate_ids
        input_qid = input
    else
        candidates_json = fetch_entities(API_URL, input)
        input_qid = input
    end
else
    # `input` is a label — search for it among the parent's referenced items.
    for qid in candidate_ids
        if extract_label(candidates_json, qid) == input
            input_qid = qid
            break
        end
    end
    input_qid === nothing && error("Could not find an item labeled \"$input\" among the entities referenced by $parent_qid.")
end

label = extract_label(candidates_json, input_qid)
values = extract_quantity_claims(
    parent_json,
    parent_qid,
    input_qid,
)

isempty(values) && error("No quantity-datatype claims found for $label ($input_qid) — inspect candidates_json manually.")

# NOTE: These are the actual MathModDB properties for "minimum
# value" / "maximum value" / "number of values". Use
# list_quantity_claims(...) below to inspect what's really on the item.
MIN_VALUE_PROPERTY = "P1614"  
MAX_VALUE_PROPERTY = "P1615"  
NUM_VALUES_PROPERTY = "P2640" 

lookup(prop) = let idx = findfirst(p -> p.first == prop, values)
    isnothing(idx) ? nothing : values[idx].second
end

# Minimum value
min_value = lookup(MIN_VALUE_PROPERTY)
if min_value === nothing
    error("Could not find minimum value of $label ($input_qid) — check MIN_VALUE_PROPERTY")
else
    println("Extracted minimum of ", label, " (", input_qid, "): ", min_value)
end

# Maximum value
max_value = lookup(MAX_VALUE_PROPERTY)
if max_value === nothing
    error("Could not find maximum value of $label ($input_qid) — check MAX_VALUE_PROPERTY")
else
    println("Extracted maximum of ", label, " (", input_qid, "): ", max_value)
end

# Number of values (rounded to integer, optional — falls back to a default)
num_values_raw = lookup(NUM_VALUES_PROPERTY)
if num_values_raw === nothing
    num_values = 42
    println("Could not find number of values for ", label, " (", input_qid, "). Set to default: ", num_values, "\n")
else
    num_values = Int(round(num_values_raw))
    println("Extracted number of values for ", label, " (", input_qid, "): ", num_values, "\n")
end

# Return the extracted values together with the input item's label
return min_value, max_value, num_values, label
end

# ------------------------------------------------------------------
# Debug helper: print every quantity-datatype property/value pair found
# on an item, so the correct MIN/MAX/NUM properties can be identified.
#
# Example:
#   list_quantity_claims("https://portal.mardi4nfdi.de/w/api.php", "Q6775627")
# ------------------------------------------------------------------
function list_quantity_claims(API_URL::String, ENTITY_ID::String)
    resp = HTTP.get(API_URL; query = Dict(
        "action" => "wbgetentities",
        "ids"    => ENTITY_ID,
        "format" => "json",
    ))
    entity_json = JSON3.read(String(resp.body))
    claims = entity_json.entities[Symbol(ENTITY_ID)].claims

    for (prop, statements) in pairs(claims)
        for stmt in statements
            mainsnak = stmt.mainsnak
            if get(mainsnak, :datatype, nothing) == "quantity" &&
               get(mainsnak, :snaktype, nothing) == "value"
                println(prop, " => ", mainsnak.datavalue.value.amount,
                        " (unit: ", mainsnak.datavalue.value.unit, ")")
            end
        end
    end
end

# ------------------------------------------------------------------
# Debug helper: print every item referenced from a parent entity,
# together with its label, so the right `input` string can be found.
#
# Example:
#   list_referenced_items("https://portal.mardi4nfdi.de/w/api.php", "Q6775627")
# ------------------------------------------------------------------
function list_referenced_items(API_URL::String, parent_qid::String)
    resp = HTTP.get(API_URL; query = Dict(
        "action" => "wbgetentities",
        "ids"    => parent_qid,
        "format" => "json",
    ))
    parent_json = JSON3.read(String(resp.body))
    claims = parent_json.entities[Symbol(parent_qid)].claims

    ids = String[]
    for (prop, statements) in pairs(claims)
        for stmt in statements
            mainsnak = stmt.mainsnak
            if get(mainsnak, :datatype, nothing) == "wikibase-item" &&
               get(mainsnak, :snaktype, nothing) == "value"
                push!(ids, String(mainsnak.datavalue.value.id))
            end
        end
    end
    ids = unique(ids)
    isempty(ids) && (println("No wikibase-item claims found on $parent_qid"); return)

    resp2 = HTTP.get(API_URL; query = Dict(
        "action" => "wbgetentities",
        "ids"    => join(ids, "|"),
        "format" => "json",
    ))
    entities_json = JSON3.read(String(resp2.body))
    for qid in ids
        labels = entities_json.entities[Symbol(qid)].labels
        label = haskey(labels, :en) ? labels[:en].value : "(no English label)"
        println(qid, " => ", label)
    end
end
