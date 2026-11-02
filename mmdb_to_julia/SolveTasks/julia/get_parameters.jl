include("helpers_wikibase.jl")

# Items with numeric values (P1566), recognized by the role qualifier
# (see get_role_values in helpers_wikibase.jl). Only the role differs:

# model parameters (Q6480341); one of them may have several values
get_parameters(api::String, qid::String; lang::String = "en") =
    get_role_values(api, qid; role_qid = "Q6480341", lang = lang)

# constants (Q6480317); exactly one value each. If the definition of the
# computational task gives no value, the constant's own item is searched
# for a "numeric value" (P1566); `from_item` marks such constants.
function get_constants(api::String, qid::String; lang::String = "en")
    constants = get_role_values(api, qid; role_qid = "Q6480317", lang = lang)
    return [
        begin
            item_values = isempty(con.values) ? get_item_values(api, con.qid) : Float64[]
            (
                label = con.label,
                qid = con.qid,
                values = isempty(con.values) ? item_values : con.values,
                from_item = isempty(con.values) && !isempty(item_values)
            )
        end
        for con in constants
    ]
end
