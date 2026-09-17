using Symbolics
using ModelingToolkit

include("latex_to_julia.jl")

# ------------------------------------------------------------------
# Convert a LaTeX formula, together with the list of symbol names
# occurring in it, into a compilable Julia function.
#
# latex_symbols gives the argument order of the returned function --
# i.e. julia_function(a1, a2, ...) matches latex_symbols[1], [2], ...
# (this list may include the LHS/output symbol itself, e.g. "u" in
# "u(R) = A*R + B/R" -- it will simply be an unused argument).
#
# Only the right-hand side is parsed/evaluated symbolically. The
# left-hand side (e.g. "u(R)" or "\sigma_{rr}") is kept purely as text
# for display -- it is never eval'd, since LaTeX subscript notation
# and function notation both produce syntax that doesn't parse back
# into a plain Julia identifier.
# ------------------------------------------------------------------
function latex_to_function(
    latex_equation::String,
    latex_symbols::Vector{String},
    label::String
)
    # Every symbol used in the formula must exist as a global
    # symbolic variable, because eval() below resolves bare
    # identifiers against this module's global scope.
    vars = Num[]

    for name in latex_symbols
        sym = Symbol(name)

        if !isdefined(@__MODULE__, sym)
            @eval $sym = Symbolics.variable($(QuoteNode(sym)))
        end

        push!(vars, @eval $sym)
    end

    julia_equation = latex_to_julia(latex_equation)
    lhs_str, rhs_str = split(julia_equation, "=")

    rhs_expr = Meta.parse(strip(rhs_str))
    rhs = eval(rhs_expr)

    println("Constructed symbolic expression: ", strip(lhs_str), " = ", rhs)

    julia_function = build_function(rhs, vars; expression = Val{false})
    println("Label of this equation: ", label, "\n")

    return (julia_function, label)
end
