include("wikibase_helpers.jl")

function get_outputs(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        api,
        entity;
        role_label = "output",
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
        (
            label = get(labels, object_qid, object_qid),
            qid = object_qid
        )
        for object_qid in object_qids
    ]
end