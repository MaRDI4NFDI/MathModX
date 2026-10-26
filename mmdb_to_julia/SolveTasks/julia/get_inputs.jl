include("helpers_wikibase.jl")

function get_inputs(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        entity;
        role_qid = "Q6480299"   # input
    )

    result === nothing && return NamedTuple[]

    object_qids = String[]
    min_values = Dict{String,Vector{Float64}}()
    max_values = Dict{String,Vector{Float64}}()
    n_values_by_qid = Dict{String,Int}()

    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        push!(object_qids, object_qid)

        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        # number of values (P2640)
        for qualifier in get(qualifiers, :P2640, [])
            amount = quantity_amount(qualifier)
            amount === nothing && continue

            n_values_by_qid[object_qid] = round(Int, amount)
            break
        end

        # minimum value (P1614) and maximum value (P1615), read directly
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
        begin
            has_bounds = haskey(min_values, object_qid) &&
                         haskey(max_values, object_qid)

            (
                label = get(labels, object_qid, object_qid),
                qid = object_qid,
                min = has_bounds ? minimum(min_values[object_qid]) : nothing,
                max = has_bounds ? maximum(max_values[object_qid]) : nothing,
                n_values = has_bounds ? get(n_values_by_qid, object_qid, 63) : nothing
            )
        end
        for object_qid in object_qids
    ]
end
