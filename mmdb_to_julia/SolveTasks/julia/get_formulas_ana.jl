include("helpers_wikibase.jl")

function get_formulas_ana(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        entity;
        role_qid = "Q6775641"   # analytical solution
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
                solution_entity;
                property_pid = "P989"   # defining formula
            )

            symbols = get_string_claims_with_qualifier_entity(
                api,
                solution_entity;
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
