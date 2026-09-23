using Symbolics
using ModelingToolkit

include("latex_to_julia.jl")

# ------------------------------------------------------------------
# Math function names that must NOT be split apart when they appear
# as a bare identifier run (e.g. "cos" must stay "cos", never be
# decomposed into single-letter symbols even if c/o/s happened to
# individually be valid symbol names).
# ------------------------------------------------------------------
const KNOWN_MATH_FUNCTIONS = Set([
    "cos", "sin", "tan", "exp", "log", "sqrt", "abs",
    "atan", "asin", "acos", "sinh", "cosh", "tanh"
])

# ------------------------------------------------------------------
# Try to decompose an identifier run into a sequence of known symbol
# names via greedy longest-match, e.g. "AR" with symbols ["A","R"]
# -> ["A", "R"]. Returns `nothing` if the run can't be fully
# decomposed (i.e. it's presumably already a single valid symbol on
# its own, or something we don't recognize -- left untouched either
# way).
# ------------------------------------------------------------------
function try_decompose(run::String, names_sorted::Vector{String})
    chars = collect(run)
    n = length(chars)
    tokens = String[]
    i = 1
    while i <= n
        matched = false
        for name in names_sorted
            nl = length(name)
            if i + nl - 1 <= n && String(chars[i:i+nl-1]) == name
                push!(tokens, name)
                i += nl
                matched = true
                break
            end
        end
        matched || return nothing
    end
    return tokens
end

# ------------------------------------------------------------------
# LaTeX (and hence latex_to_julia's output) allows implicit
# multiplication by simply writing symbols next to each other, e.g.
# "AR" meaning A*R -- but Julia's parser reads "AR" as ONE identifier
# unless told otherwise. This scans for identifier runs that aren't
# a known symbol or math function, and -- only if the WHOLE run can
# be decomposed into a sequence of known symbol names -- inserts
# explicit "*" between them.
# ------------------------------------------------------------------
function insert_implicit_multiplication(expr_str::String, symbol_names::Vector{String})
    symset = Set(symbol_names)
    names_sorted = sort(collect(symset), by = length, rev = true)

    chars = collect(expr_str)
    len = length(chars)
    io = IOBuffer()

    identifier_start(c) = isletter(c) || c == '_'
    identifier_char(c)  = isletter(c) || isdigit(c) || c == '_'

    pos = 1
    while pos <= len
        c = chars[pos]
        if identifier_start(c)
            start = pos
            pos += 1
            while pos <= len && identifier_char(chars[pos])
                pos += 1
            end
            run = String(chars[start:pos-1])

            if run in symset || run in KNOWN_MATH_FUNCTIONS
                print(io, run)
            else
                decomposed = try_decompose(run, names_sorted)
                print(io, decomposed === nothing ? run : join(decomposed, "*"))
            end
        else
            print(io, c)
            pos += 1
        end
    end

    return String(take!(io))
end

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
    # identifiers against this module's global scope. The raw LaTeX
    # symbol name (e.g. "\ell") must go through the SAME conversion
    # as the formula itself (-> "ℓ"), since that's the identifier
    # the converted right-hand side will actually reference.
    converted_symbols = [latex_to_julia(name; verbose = false) for name in latex_symbols]
    vars = Num[]

    for name in converted_symbols
        sym = Symbol(name)

        if !isdefined(@__MODULE__, sym)
            @eval $sym = Symbolics.variable($(QuoteNode(sym)))
        end

        push!(vars, @eval $sym)
    end

    julia_equation = latex_to_julia(latex_equation)
    julia_equation = insert_implicit_multiplication(julia_equation, converted_symbols)
    lhs_str, rhs_str = split(julia_equation, "=")

    rhs_expr = Meta.parse(strip(rhs_str))
    rhs = eval(rhs_expr)

    println("Constructed symbolic expression: ", strip(lhs_str), " = ", rhs)

    julia_function = build_function(rhs, vars...; expression = Val{false})

    println("Label of this equation: ", label, "\n")

    return (julia_function, label, julia_equation)
end
