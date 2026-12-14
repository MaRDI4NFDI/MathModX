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

# Mathematical constants that are always available (bound in Base), never
# part of a task's own symbol list, and so must be recognized separately
# during decomposition -- e.g. "\pi\sqrt{...}" converts to "πsqrt(...)",
# glued together with no separator.
const KNOWN_MATH_CONSTANTS = Set(["π"])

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
    decompose_pool = sort(
        collect(union(symset, KNOWN_MATH_FUNCTIONS, KNOWN_MATH_CONSTANTS)),
        by = length, rev = true
    )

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
                decomposed = try_decompose(run, decompose_pool)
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
# Collect the bare identifiers (variables / constants) used in a parsed
# expression. Function names in call position (sqrt, cos, +, ...) are
# skipped.
# ------------------------------------------------------------------
function free_identifiers!(acc::Set{Symbol}, ex)
    if ex isa Symbol
        push!(acc, ex)
    elseif ex isa Expr
        if ex.head == :comparison
            # args alternate operand, operator, operand, ... -- skip the operators
            for a in ex.args[1:2:end]
                free_identifiers!(acc, a)
            end
        else
            first_arg = ex.head == :call ? 2 : 1
            for a in ex.args[first_arg:end]
                free_identifiers!(acc, a)
            end
        end
    end
    return acc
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

    julia_equation = latex_to_julia(latex_equation; strict = true)
    julia_equation = insert_implicit_multiplication(julia_equation, converted_symbols)
    parts = split_equation(julia_equation)
    parts === nothing && error("Solution \"", label, "\": no \"=\" found in the formula (converted): ", julia_equation)
    lhs_str, rhs_str = parts

    rhs_expr = Meta.parse(strip(rhs_str))

    # Every identifier in the formula must be either one of this solution's
    # listed symbols or a known constant; otherwise eval() below would fail
    # with an unhelpful "UndefVarError". This typically means the formula
    # uses a symbol that is missing under "in defining formula" on the portal.
    known = Set(Symbol.(converted_symbols))
    union!(known, Symbol.(collect(KNOWN_MATH_CONSTANTS)))
    unknown = setdiff(free_identifiers!(Set{Symbol}(), rhs_expr), known)

    if !isempty(unknown)
        error(
            "Solution \"", label, "\": the formula uses symbol(s) ",
            join(sort(string.(collect(unknown))), ", "),
            " that are not listed under \"in defining formula\".\n",
            "Formula (converted): ", julia_equation
        )
    end

    rhs = eval(rhs_expr)

    println("  Constructed symbolic expression: ", strip(lhs_str), " = ", rhs)

    julia_function = build_function(rhs, vars...; expression = Val{false})

    # println("Label of this equation: ", label, "\n")

    return (julia_function, label, julia_equation)
end


# ------------------------------------------------------------------
# Convert a LaTeX inequality (e.g. a constraint such as
# "x^2+y^2 > a^2"), together with the list of symbol names occurring
# in it, into a plain Julia function returning true/false.
#
# As with latex_to_function, latex_symbols gives the argument order:
# predicate(a1, a2, ...) matches latex_symbols[1], [2], ... The
# function is built with ordinary arguments (no symbolic variables are
# involved), so it must be called via Base.invokelatest.
# ------------------------------------------------------------------
function latex_to_predicate(
    latex_inequality::String,
    latex_symbols::Vector{String},
    label::String
)
    converted_symbols = [latex_to_julia(name; verbose = false) for name in latex_symbols]

    julia_str = latex_to_julia(latex_inequality; verbose = true, strict = true)
    julia_str = insert_implicit_multiplication(julia_str, converted_symbols)
    expr = Meta.parse(julia_str)
    println("  Constructed symbolic expression: ", expr)

    known = Set(Symbol.(converted_symbols))
    union!(known, Symbol.(collect(KNOWN_MATH_CONSTANTS)))
    unknown = setdiff(free_identifiers!(Set{Symbol}(), expr), known)

    if !isempty(unknown)
        error(
            "Constraint \"", label, "\": the inequality uses symbol(s) ",
            join(sort(string.(collect(unknown))), ", "),
            " that are not listed under \"in defining formula\".\n",
            "Inequality (converted): ", julia_str
        )
    end

    arg_syms = Symbol.(converted_symbols)
    return eval(Expr(:->, Expr(:tuple, arg_syms...), Expr(:block, expr)))
end
