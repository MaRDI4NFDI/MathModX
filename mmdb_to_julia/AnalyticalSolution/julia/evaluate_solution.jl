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

function evaluate_solution(
    parameters::Vector{<:NamedTuple{(:label, :qid, :value)}},
    inputs::Vector{<:NamedTuple{(:label, :qid, :min, :max, :n_values)}},
    outputs::Vector{<:NamedTuple{(:label, :qid)}}
)

	println("HALLO evaluate") 
	
    if length(inputs) == 1
        println("HALLO 1D")
    elseif length(inputs) == 2
        println("HALLO 2D")
    else
        println("Evaluation only possible for functions in 1d or in 2d")
        return
    end

    # ------------------------------------------------------------
    # Parameters -> @parameters, each carrying its numeric value
    # (or `nothing` if the portal doesn't specify one)
    # ------------------------------------------------------------
    param_syms = Dict{String,Num}()
    param_values = Dict{Num,Union{Float64,Nothing}}()

    for par in parameters
        sym_name = safe_symbol(par.label)
        sym = only(@parameters $sym_name)
        param_syms[par.qid] = sym
        param_values[sym] = par.value
    end

    # ------------------------------------------------------------
    # Inputs -> @variables, each carrying its [min, max] range and
    # number of discretization points (or `nothing` if unspecified)
    # ------------------------------------------------------------
    input_syms = Dict{String,Num}()
    input_ranges = Dict{Num,Union{Tuple{Float64,Float64,Int},Nothing}}()

    for inp in inputs
        sym_name = safe_symbol(inp.label)
        sym = only(@variables $sym_name)
        input_syms[inp.qid] = sym
        input_ranges[sym] = inp.min === nothing ?
            nothing : (inp.min, inp.max, inp.n_values)
    end

    # ------------------------------------------------------------
    # Outputs -> @variables (the dependent/solved-for quantities)
    # ------------------------------------------------------------
    output_syms = Dict{String,Num}()

    for out in outputs
        sym_name = safe_symbol(out.label)
        sym = only(@variables $sym_name)
        output_syms[out.qid] = sym
    end

    # ------------------------------------------------------------
    # Report what was built
    # ------------------------------------------------------------
    println()
    println("=== Symbolic system ===")

    println("Parameters (@parameters):")
    for par in parameters
        sym = param_syms[par.qid]
        val = param_values[sym]
        println(
            "  ", sym, " = ", val === nothing ? "<no value>" : val,
            "  (", par.label, ", ", par.qid, ")"
        )
    end

    println("Input variables (@variables):")
    for inp in inputs
        sym = input_syms[inp.qid]
        range = input_ranges[sym]
        range_str = range === nothing ?
            "<no range>" : string("[", range[1], ", ", range[2], "], n=", range[3])
        println("  ", sym, " in ", range_str, "  (", inp.label, ", ", inp.qid, ")")
    end

    println("Output variables (@variables):")
    for out in outputs
        sym = output_syms[out.qid]
        println("  ", sym, "  (", out.label, ", ", out.qid, ")")
    end
    println()

    return (
        param_syms = param_syms,
        param_values = param_values,
        input_syms = input_syms,
        input_ranges = input_ranges,
        output_syms = output_syms
    )
end
