include("wikibase_helpers.jl")

# Initial values of the ODE(s) of an initial value problem.
# They are recognized by the qualifier "object has role" =
# "initial value of an ODE"; the numeric value is read from the
# numeric-value qualifier of the same statement (as for parameters).
function get_values_ivp(
    api::String,
    qid::String;
    lang::String = "en"
)
    entity = wb_get_entity_claims(api, qid)

    result = statements_with_role(
        api,
        entity;
        role_label = "initial value of an ODE",
        lang = lang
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

        for (_, qualifier_values) in pairs(qualifiers)
            for qualifier in qualifier_values
                value = quantity_amount(qualifier)
                value === nothing && continue

                push!(get!(values_by_qid, object_qid, Float64[]), value)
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
            values = get(values_by_qid, object_qid, Float64[])
        )
        for object_qid in object_qids
    ]
end
