include("helpers_wikibase.jl")

function get_formulas_ana(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        api,
        entity;
        role_label = "analytical solution",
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
            solution_entity = wb_get_entity_claims(api, object_qid)

            formula = get_string_claim(
                api,
                solution_entity;
                property_label = "defining formula",
                lang = lang
            )

            symbols = get_string_claims_with_qualifier_entity(
                api,
                solution_entity;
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
