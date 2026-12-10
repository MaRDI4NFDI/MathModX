# =======================================================
# MathModX = Making MathModDB eXecutable (making the computational tasks of MathModDB executable)
# Definitions of quantities, shared by the analytical-solution branch and the
# initial-value-problem branch.
#
# A task can carry items with the role "definition" (Q7268735), e.g. the
# terminal velocity of a free fall with air drag:
#     v_\infty \equiv \sqrt{\frac{2 m g}{\rho c_d A}}
# (a definition says what a quantity is, so "\equiv" separates the two sides;
# a plain "=" works as well)
# Like every formula item, a definition has a "defining formula" and "in
# defining formula" symbols with "symbol represents" QIDs. It is used wherever
# a symbol of a formula is NEITHER a parameter, constant, input, output
# (analytical branch) nor time, state variable, parameter, constant (IVP branch):
# the symbol is then replaced by the defined expression. Definitions may use
# other definitions.
#
# The definitions are a kind of quantity information like parameters,
# constants, inputs and outputs: read by get_definitions (get_formulas.jl)
# in read_task_basics (helpers_task.jl), listed in the console by
# print_definitions, compiled by compile_definitions in compute_ana /
# compute_ivp, and stored in the settings file, so that rerun works without
# the portal.
# =======================================================

const DEFINITION_ROLE_QID = "Q7268735"

# Index of the symbol that the formula defines (its left-hand side, e.g.
# v_\infty in "v_\infty \equiv ..."; "=" is accepted too), or 0 if it cannot be found.
function definition_lhs_index(formula, symbols, item_qid)
    if formula !== nothing && occursin(r"\\equiv|≡|=", formula)
        lhs = String(first(split(String(formula), r"\\equiv|≡|="; limit = 2)))
        lhs = replace(lhs, r"\([^()]*\)\s*$" => "")      # drop an argument list: v(t) -> v
        name = replace(lhs, r"[\s{}]" => "")
        for (i, s) in enumerate(symbols)
            replace(s.symbol, r"[\s{}]" => "") == name && return i
        end
    end
    i = findfirst(s -> s.represents_qid == item_qid, symbols)
    return i === nothing ? 0 : i
end

# Console listing of the definitions of a task (the fourth kind of quantity
# information next to parameters, constants, inputs and outputs; used by
# read_task_basics and by rerun.jl).
function print_definitions(definitions)
    print_header("Definitions (", DEFINITION_ROLE_QID, "):")
    isempty(definitions) && println("-> none found")
    for (i, d) in enumerate(definitions)
        printstyled("$i: "; color = :red); println(d.label, " (", qid_text(d.qid), ")")
        if d.formula === nothing
            println("  defining formula: <not found>")
        else
            println("  defining formula: ", d.formula)
        end
        if isempty(d.symbols)
            println("  symbols: <none found>")
        else
            println("  symbols:")
            for s in d.symbols
                represents_str = s.represents_label === nothing ?
                    "<not specified>" :
                    string(s.represents_label, " (", qid_text(s.represents_qid), ")")
                println("    ", s.symbol, " -> ", represents_str)
            end
        end
    end
    println()
end

# Compile the definitions (they were listed by print_definitions). A
# definition without formula or symbols, or one that cannot be compiled, is
# reported and then simply not available.
function compile_definitions(definitions)
    compiled = NamedTuple[]
    problems = false
    for d in definitions
        lhs = definition_lhs_index(d.formula, d.symbols, d.qid)
        if d.formula === nothing || isempty(d.symbols)
            problems = true
            println("Definition ", d.label, " (", qid_text(d.qid), ") cannot be used: formula or symbols missing.")
            push!(compiled, merge(d, (lhs_index = lhs,)))
            continue
        end
        try
            # (latex_to_function prints the constructed expression: not wanted here,
            # the definitions have just been listed)
            compiled_function, _, converted_formula = redirect_stdout(devnull) do
                latex_to_function(d.formula, [s.symbol for s in d.symbols], d.label)
            end
            push!(compiled, merge(d, (compiled_function = compiled_function,
                                      converted_formula = converted_formula,
                                      lhs_index = lhs)))
        catch err
            problems = true
            printstyled("Definition ", d.label, " (", qid_text(d.qid), ") cannot be used: ",
                        sprint(showerror, err), "\n"; color = :yellow)
            push!(compiled, merge(d, (lhs_index = lhs,)))
        end
    end
    problems && println()
    return compiled
end

# The compiled definitions by the QIDs they can be looked up with: the QID of
# the definition item itself and the QID of the quantity its left-hand side
# symbol represents.
function definition_table(definitions)
    defs = Dict{String,Any}()
    for d in definitions
        haskey(d, :compiled_function) && d.compiled_function !== nothing || continue
        keys = String[d.qid]
        i = get(d, :lhs_index, 0)
        if i > 0 && d.symbols[i].represents_qid !== nothing
            push!(keys, d.symbols[i].represents_qid)
        end
        for k in unique(keys)
            if haskey(defs, k) && defs[k].qid != d.qid
                println("Warning: several definitions for ", qid_text(k), "; using ", defs[k].label,
                        " (", qid_text(defs[k].qid), "), ignoring ", d.label, " (", qid_text(d.qid), ").")
                continue
            end
            defs[k] = d
        end
    end
    return defs
end

# The quantities a definition finally depends on (QIDs; "sym:<symbol>" for a
# symbol without QID), also through other definitions. Stops with an error
# if definitions refer to each other in a circle.
function definition_leaves(key::String, defs; visiting::Vector{String} = String[])
    d = defs[key]
    key in visiting && error("Definitions refer to each other in a circle: ",
                             join(vcat(visiting, key), " -> "))
    leaves = String[]
    for (k, s) in enumerate(d.symbols)
        k == get(d, :lhs_index, 0) && continue
        q = s.represents_qid
        if q !== nothing && haskey(defs, q)
            append!(leaves, definition_leaves(q, defs; visiting = vcat(visiting, key)))
        else
            push!(leaves, q === nothing ? string("sym:", s.symbol) : q)
        end
    end
    return unique(leaves)
end

# The compiled definitions that the symbols of a formula use, directly or through
# other definitions, each one once, in the order of first use (`defs` is
# definition_table(...)). Used for the plot titles ("<formula> where <definitions>").
function used_definitions(symbols, defs)
    found = Any[]
    seen = String[]
    function visit(syms)
        for s in syms
            q = s.represents_qid
            (q === nothing || !haskey(defs, q)) && continue
            d = defs[q]
            d.qid in seen && continue
            push!(seen, d.qid)
            push!(found, d)
            visit(d.symbols)
        end
    end
    visit(symbols)
    return found
end
