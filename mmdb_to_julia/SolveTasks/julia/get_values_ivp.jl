include("helpers_wikibase.jl")

# Initial conditions of an initial value problem.
# They are recognized by the qualifier "object has role" =
# "initial condition". Each initial condition is an item with a
# LaTeX "defining formula" and "in defining formula" symbols, exactly like
# analytical solutions. The formula is the initial condition itself, e.g.
# S(0) = S_0; the actual initial values (S_0) are parameters.
function get_values_ivp(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        entity;
        role_qid = "Q6534264"   # initial condition
    )

    result === nothing && return NamedTuple[]

    object_qids = String[]

    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        push!(object_qids, object_qid)
    end

    object_qids = unique(object_qids)
    isempty(object_qids) && return NamedTuple[]

    labels = wb_get_labels(
        api,
        object_qids;
        lang = lang
    )

    return [
        begin
            ic_entity = wb_get_entity_claims(api, object_qid)

            formula = get_string_claim(
                ic_entity;
                property_pid = "P989"   # defining formula
            )

            symbols = get_string_claims_with_qualifier_entity(
                api,
                ic_entity;
                property_pid = "P983",   # in defining formula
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
