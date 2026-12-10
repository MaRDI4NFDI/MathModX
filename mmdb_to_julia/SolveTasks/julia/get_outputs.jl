include("helpers_wikibase.jl")

function get_outputs(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        entity;
        role_qid = "Q6480295"   # output
    )

    result === nothing && return NamedTuple[]

    object_qids = String[]
    min_values = Dict{String,Vector{Float64}}()
    max_values = Dict{String,Vector{Float64}}()

    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        push!(object_qids, object_qid)

        # optional range of the output: minimum value (P1614) and maximum
        # value (P1615), each one on its own optional; used as y range of the plots
        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        for qualifier in get(qualifiers, :P1614, [])
            value = quantity_amount(qualifier)
            value === nothing || push!(get!(min_values, object_qid, Float64[]), value)
        end

        for qualifier in get(qualifiers, :P1615, [])
            value = quantity_amount(qualifier)
            value === nothing || push!(get!(max_values, object_qid, Float64[]), value)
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
            min = haskey(min_values, object_qid) ? minimum(min_values[object_qid]) : nothing,
            max = haskey(max_values, object_qid) ? maximum(max_values[object_qid]) : nothing
        )
        for object_qid in object_qids
    ]
end