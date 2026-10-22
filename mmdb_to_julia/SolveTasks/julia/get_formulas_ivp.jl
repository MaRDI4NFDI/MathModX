include("wikibase_helpers.jl")

# Right-hand sides of the ODE(s) of an initial value problem.
# They are recognized by the qualifier "object has role" =
# "right-hand-side of an ODE". Each right-hand side is an item with a
# LaTeX "defining formula" and "in defining formula" symbols, exactly like
# analytical solutions.
function get_formulas_ivp(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        api,
        entity;
        role_label = "right-hand-side of an ODE",
        lang = lang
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
            rhs_entity = wb_get_entity_claims(api, object_qid)

            formula = get_string_claim(
                api,
                rhs_entity;
                property_label = "defining formula",
                lang = lang
            )

            symbols = get_string_claims_with_qualifier_entity(
                api,
                rhs_entity;
                property_label = "in defining formula",
                qualifier_label = "symbol represents",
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
