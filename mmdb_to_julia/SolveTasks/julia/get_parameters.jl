include("helpers_wikibase.jl")

function get_parameters(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        entity;
        role_qid = "Q6480341"   # parameter
    )

    result === nothing && return NamedTuple[]

    object_qids = String[]
    values_by_qid = Dict{String,Vector{Float64}}()

    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        push!(object_qids, object_qid)

        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        # Collect EVERY "numeric value" (P1566) qualifier, not just the
        # first, so an item can carry more than one value -- e.g. to sweep
        # a parameter across several values for comparison plots.
        for qualifier in get(qualifiers, :P1566, [])
            value = quantity_amount(qualifier)
            value === nothing && continue

            push!(get!(values_by_qid, object_qid, Float64[]), value)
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
            values = get(values_by_qid, object_qid, Float64[])
        )
        for object_qid in object_qids
    ]
end
