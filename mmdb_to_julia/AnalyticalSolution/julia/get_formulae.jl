using HTTP
using JSON3
using Symbolics
using ModelingToolkit

function get_formula(API_URL::String, ENTITY_ID::String)

# --------------------------------------------------------
# 1. Query the Wikibase API for the raw entity data (JSON)
# --------------------------------------------------------
function fetch_entity(api_url::String, entity_id::String)
    resp = HTTP.get(api_url; query = Dict(
        "action" => "wbgetentities",
        "ids"    => entity_id,
        "format" => "json",
    ))
    return JSON3.read(String(resp.body))
end

# -------------------------------------------------------------------
# 2a. Extract the entity's label (default: English, with fallback)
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
# 2b. Extract all "math"-datatype claims (these hold raw LaTeX values)
# -------------------------------------------------------------------
function extract_latex_claims(entity_json, entity_id::String)
    claims = entity_json.entities[Symbol(entity_id)].claims
    formulas = Pair{String,String}[]  # property_id => latex string

    for (prop, statements) in pairs(claims)
        for stmt in statements
            mainsnak = stmt.mainsnak
            if get(mainsnak, :datatype, nothing) == "math" &&
               get(mainsnak, :snaktype, nothing) == "value"
                latex = mainsnak.datavalue.value
                push!(formulas, String(prop) => String(latex))
            end
        end
    end
    return formulas
end

# ------------------------------------------------------------------
# 3. Run extraction and find the LaTeX formula
# ------------------------------------------------------------------
entity_json = fetch_entity(API_URL, ENTITY_ID)
label = extract_label(entity_json, ENTITY_ID)
formulas = extract_latex_claims(entity_json, ENTITY_ID)

isempty(formulas) && error("No math-datatype claims found — inspect entity_json manually.")

# Property P989 = "defining formula" on this item
latex_eq = let idx = findfirst(p -> p.first == "P989", formulas)
    isnothing(idx) ? formulas[1].second : formulas[idx].second
end
println("Extracted formula from ", ENTITY_ID, ": ", latex_eq)

# ------------------------------------------------------------------
# 4. Convert from LaTeX to a compilable Julia function
# ------------------------------------------------------------------
julia_eq = latex_to_julia(latex_eq)
lhs_str, rhs_str = split(julia_eq, "=")
lhs_expr = Meta.parse(strip(lhs_str))
rhs_expr = Meta.parse(strip(rhs_str))
equation = eval(lhs_expr) ~ eval(rhs_expr)
println("Constructed MTK Equation: ", equation)
julia_func = build_function(equation.rhs, [x, y, p, a]; expression = Val{false})
println("Label of this equation: ", label, "\n")

return(julia_func, label)
end