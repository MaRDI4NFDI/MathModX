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

    object_qids = String[]
    value_by_qid = Dict{String,Float64}()

    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        push!(object_qids, object_qid)

        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        for (_, qualifier_values) in pairs(qualifiers)
            haskey(value_by_qid, object_qid) && break

            for qualifier in qualifier_values
                value = quantity_amount(qualifier)
                value === nothing && continue

                value_by_qid[object_qid] = value
                break
            end
        end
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
            qid = object_qid,
            value = get(value_by_qid, object_qid, nothing)
        )
        for object_qid in object_qids
    ]
end
