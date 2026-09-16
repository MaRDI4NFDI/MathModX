include("wikibase_helpers.jl")

function get_parameters(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        api,
        entity;
        role_label = "parameter",
        lang = lang
    )

    result === nothing && return NamedTuple[]

    raw_results = Tuple{String,Float64}[]

    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        for (_, qualifier_values) in pairs(qualifiers)
            for qualifier in qualifier_values
                value = quantity_amount(qualifier)
                value === nothing && continue

                push!(raw_results, (object_qid, value))
            end
        end
    end

    isempty(raw_results) && return NamedTuple[]

    object_qids = unique(first.(raw_results))

    labels = wb_get_labels(
        api,
        object_qids;
        lang = lang
    )

    return [
        (
            label = get(labels, object_qid, object_qid),
            qid = object_qid,
            value = value
        )
        for (object_qid, value) in raw_results
    ]
end