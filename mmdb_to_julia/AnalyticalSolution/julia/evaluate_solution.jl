using Symbolics
using ModelingToolkit

# ===============================
# Evaluate an analytical solution
# in ONE or in TWO dimensions
# ===============================

# Turn a human-readable label into a clean identifier for display.
# (Symbolics.@parameters/@variables with $-interpolation don't actually
# require valid Julia syntax in the name since they bypass the parser --
# but a readable name makes the printed system useful.)
function safe_symbol(label::String)
    cleaned = replace(strip(label), r"[^A-Za-z0-9_]+" => "_")
    cleaned = replace(cleaned, r"_+" => "_")
    cleaned = strip(cleaned, '_')
    isempty(cleaned) && (cleaned = "x")
    occursin(r"^[0-9]", cleaned) && (cleaned = "_" * cleaned)
    return Symbol(cleaned)
end

# Resolve one compiled-function argument's numeric value, given the role
# assigned to it (:parameter carries the value itself, :input carries the
# axis index into `coords`, :output is an unused placeholder).
function resolve_arg(role, coords)
    kind, payload = role
    kind == :parameter && return payload
    kind == :input && return coords[payload]
    return 0.0  # :output -- the LHS symbol itself, unused by the RHS
end

function evaluate_solution(
    parameters::Vector{<:NamedTuple{(:label, :qid, :value)}},
    inputs::Vector{<:NamedTuple{(:label, :qid, :min, :max, :n_values)}},
    outputs::Vector{<:NamedTuple{(:label, :qid)}},
    solutions::Vector{<:NamedTuple}
)

    if length(inputs) == 1
        println("HALLO 1D")
    elseif length(inputs) == 2
        println("HALLO 2D")
    else
        println("Evaluation only possible for functions in 1d or in 2d")
        return
    end

    # ------------------------------------------------------------
    # Build the MTK-tagged symbolic system: parameters get
    # @parameters (carrying their numeric value), inputs and
    # outputs get @variables (inputs also carry their [min,max]
    # range and point count). Everything is indexed by QID so it
    # can be matched against each solution's "symbol represents"
    # metadata below.
    # ------------------------------------------------------------
    param_syms   = Dict{String,Num}()
    param_values = Dict{String,Union{Float64,Nothing}}()

    for par in parameters
        sym_name = safe_symbol(par.label)
        sym = only(@parameters $sym_name)
        param_syms[par.qid]   = sym
        param_values[par.qid] = par.value
    end

    input_syms   = Dict{String,Num}()
    input_ranges = Dict{String,Union{Tuple{Float64,Float64,Int},Nothing}}()

    for inp in inputs
        sym_name = safe_symbol(inp.label)
        sym = only(@variables $sym_name)
        input_syms[inp.qid] = sym
        input_ranges[inp.qid] = inp.min === nothing ?
            nothing : (inp.min, inp.max, inp.n_values)
    end

    output_syms = Dict{String,Num}()

    for out in outputs
        sym_name = safe_symbol(out.label)
        sym = only(@variables $sym_name)
        output_syms[out.qid] = sym
    end

    println()
    println("=== Symbolic system ===")
    println("Parameters (@parameters):")
    for par in parameters
        val = param_values[par.qid]
        println(
            "  ", param_syms[par.qid], " = ", val === nothing ? "<no value>" : val,
            "  (", par.label, ", ", par.qid, ")"
        )
    end
    println("Input variables (@variables):")
    for inp in inputs
        range = input_ranges[inp.qid]
        range_str = range === nothing ?
            "<no range>" : string("[", range[1], ", ", range[2], "], n=", range[3])
        println("  ", input_syms[inp.qid], " in ", range_str, "  (", inp.label, ", ", inp.qid, ")")
    end
    println("Output variables (@variables):")
    for out in outputs
        println("  ", output_syms[out.qid], "  (", out.label, ", ", out.qid, ")")
    end
    println()

    # ------------------------------------------------------------
    # Which inputs actually have a range to build a grid over, in
    # a fixed order (this order defines "axis 1", "axis 2", ...).
    # ------------------------------------------------------------
    varying_input_qids = [inp.qid for inp in inputs if input_ranges[inp.qid] !== nothing]

    if length(varying_input_qids) != length(inputs)
        println("Warning: some input variables have no specified range -- cannot build a grid for them.")
    end

    axis_ranges = Tuple(
        range(input_ranges[qid][1], input_ranges[qid][2], input_ranges[qid][3])
        for qid in varying_input_qids
    )

    # ------------------------------------------------------------
    # For each solution with a compiled function, resolve every one
    # of its symbols to a role (parameter value, input axis, or
    # unused output placeholder) using the "symbol represents" QID
    # gathered by get_solutions.jl, then evaluate the compiled
    # function over the full input grid.
    # ------------------------------------------------------------
    results = NamedTuple[]

    for sol in solutions
        println("Evaluating: ", sol.label, " (", sol.qid, ")")

        if !haskey(sol, :compiled_function) || sol.compiled_function === nothing
            println("  (no compiled function available -- skipping)")
            continue
        end

        roles = Vector{Tuple{Symbol,Any}}(undef, length(sol.symbols))
        unresolved = String[]

        for (i, s) in enumerate(sol.symbols)
            qid = s.represents_qid

            if qid !== nothing && haskey(param_values, qid)
                roles[i] = (:parameter, param_values[qid])
            elseif qid !== nothing && qid in varying_input_qids
                axis = findfirst(==(qid), varying_input_qids)
                roles[i] = (:input, axis)
            elseif qid !== nothing && haskey(output_syms, qid)
                roles[i] = (:output, nothing)
            else
                roles[i] = (:unknown, nothing)
                push!(unresolved, s.symbol)
            end
        end

        if !isempty(unresolved)
            println(
                "  Skipping: could not resolve symbol(s) ", join(unresolved, ", "),
                " to a known parameter, input, or output"
            )
            continue
        end

        missing_params = [s.symbol for (s, r) in zip(sol.symbols, roles)
                           if r[1] == :parameter && r[2] === nothing]
        if !isempty(missing_params)
            println("  Skipping: parameter(s) ", join(missing_params, ", "), " have no numeric value")
            continue
        end

        grid = Iterators.product(axis_ranges...)

        values = map(grid) do coords
            args = [resolve_arg(role, coords) for role in roles]
            sol.compiled_function(args...)
        end

        println("  Evaluated on a grid of size ", size(values),
                "; value range [", minimum(values), ", ", maximum(values), "]")

        push!(results, (
            label  = sol.label,
            qid    = sol.qid,
            axes   = axis_ranges,
            values = values
        ))
    end
    println()

    return (
        param_syms    = param_syms,
        param_values  = param_values,
        input_syms    = input_syms,
        input_ranges  = input_ranges,
        output_syms   = output_syms,
        results       = results
    )
end
