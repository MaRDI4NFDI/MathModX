include("helpers_wikibase.jl")

function get_inputs(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        api,
        entity;
        role_label = "input",
        lang = lang
    )

    result === nothing && return NamedTuple[]

    qualifier_labels = result.qualifier_labels
    role_pids = result.role_pids

    # Find the property labeled "number of values"
    nvalues_pid = nothing

    for (pid, label) in qualifier_labels
        if lowercase(strip(label)) == "number of values"
            nvalues_pid = pid
            break
        end
    end

    object_qids = String[]
    lower_bounds = Dict{String,Vector{Float64}}()
    upper_bounds = Dict{String,Vector{Float64}}()
    n_values_by_qid = Dict{String,Int}()

    for statement in result.statements
        object_qid = statement_object_qid(statement)
        object_qid === nothing && continue

        push!(object_qids, object_qid)

        qualifiers = get(statement, :qualifiers, nothing)
        qualifiers === nothing && continue

        if nvalues_pid !== nothing
            nvalue_qualifiers = get(
                qualifiers,
                Symbol(nvalues_pid),
                nothing
            )

            if nvalue_qualifiers !== nothing
                for qualifier in nvalue_qualifiers
                    amount = quantity_amount(qualifier)
                    amount === nothing && continue

                    n_values_by_qid[object_qid] = round(Int, amount)
                    break
                end
            end
        end

        # Collect all quantity-valued qualifiers except role and n_values
        for (pid_symbol, qualifier_values) in pairs(qualifiers)
            pid = String(pid_symbol)

            pid in role_pids && continue
            nvalues_pid !== nothing && pid == nvalues_pid && continue

            for qualifier in qualifier_values
                bounds = quantity_bounds(qualifier)
                bounds === nothing && continue

                lower, upper = bounds

                push!(
                    get!(lower_bounds, object_qid, Float64[]),
                    lower
                )

                push!(
                    get!(upper_bounds, object_qid, Float64[]),
                    upper
                )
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
        begin
            has_bounds = haskey(lower_bounds, object_qid) &&
                         !isempty(lower_bounds[object_qid])

            (
                label = get(labels, object_qid, object_qid),
                qid = object_qid,
                min = has_bounds ? minimum(lower_bounds[object_qid]) : nothing,
                max = has_bounds ? maximum(upper_bounds[object_qid]) : nothing,
                n_values = has_bounds ? get(n_values_by_qid, object_qid, 63) : nothing
            )
        end
        for object_qid in object_qids
    ]
end
