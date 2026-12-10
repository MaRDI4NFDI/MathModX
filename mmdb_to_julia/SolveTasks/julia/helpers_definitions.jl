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
    print_definition_items(definitions)
    println()
end

# the numbered entries of the listing (formula and symbols of every definition)
function print_definition_items(definitions)
    for (i, d) in enumerate(definitions)
        printstyled("$i: "; color = :red); print(d.label, " (", qid_text(d.qid), ")")
        # a definition that was not given in the task but found by the QID of the quantity
        # (see add_missing_definitions), marked in yellow like a constant whose value comes from its own item
        get(d, :from_item, false) && printstyled("   [taken from the definition's own item]"; color = :yellow)
        println()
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

# ---------------------------------------------------------------------------
# Definitions that are missing in a task are found automatically by the QID of
# the quantity: the item of a quantity that a formula uses (its "symbol
# represents" QID) may itself carry a "defining formula" (P989) with its symbols
# (P983, each with P984), exactly like a definition item listed in the task.
# ---------------------------------------------------------------------------

# The item `qid` as a definition (label, qid, formula, symbols), like the elements
# that get_definitions returns, or nothing if the item has no defining formula of
# the form "<quantity> \equiv <expression>" (or "=") with symbols.
function fetch_definition_item(api::String, qid::String; lang::String = "en")
    item = wb_get_entity_claims(api, qid)
    formula = get_string_claim(item; property_pid = "P989")   # defining formula
    (formula === nothing || !occursin(r"\\equiv|≡|=", formula)) && return nothing
    symbols = get_string_claims_with_qualifier_entity(
        api, item;
        property_pid = "P983",    # in defining formula
        qualifier_pid = "P984",   # symbol represents
        lang = lang
    )
    isempty(symbols) && return nothing
    label = get(wb_get_labels(api, [qid]; lang = lang), qid, qid)
    return (label = label, qid = qid, formula = formula, symbols = symbols)
end

# Look for the quantities of the formulas (lists of items with `symbols`: e.g. the
# constraints and analytical solutions, or the initial conditions and governing
# equations) that are neither parameter, constant, input, output nor defined in the
# task, and try to find a definition for each by its QID (also for the quantities
# these definitions use). Returns `basics` with the definitions found added, all
# of them marked by the field from_item (true: found by the QID), and lists ALL
# definitions in the console (print_definitions). Needs the
# portal, so it belongs to run_ana / run_ivp, not to compute_* (rerun reads the
# definitions found from the settings file).
function add_missing_definitions(api::String, basics, formula_lists...)
    known = Set{String}()
    for list in (basics.parameters, basics.constants, basics.inputs, basics.outputs), x in list
        push!(known, x.qid)
    end
    mark_known!(d) = begin
        push!(known, d.qid)
        i = definition_lhs_index(d.formula, d.symbols, d.qid)
        i > 0 && d.symbols[i].represents_qid !== nothing && push!(known, d.symbols[i].represents_qid)
    end
    for d in basics.definitions
        mark_known!(d)
    end

    wanted = String[]
    want!(symbols) = for s in symbols
        q = s.represents_qid
        (q === nothing || q in known || q in wanted) || push!(wanted, q)
    end
    for list in formula_lists, f in list
        want!(f.symbols)
    end

    added = NamedTuple[]
    while !isempty(wanted)
        q = popfirst!(wanted)
        q in known && continue
        push!(known, q)                       # each quantity is tried once
        d = try
            fetch_definition_item(api, q)
        catch
            nothing
        end
        d === nothing && continue
        push!(added, d)
        mark_known!(d)
        want!(d.symbols)
    end

    # ONE listing of all definitions, those given in the task and those found by
    # the QID (marked by from_item = true); this is where the "Definitions" are
    # listed in the console (read_task_basics only reads them)
    all_definitions = NamedTuple[]
    for d in basics.definitions
        push!(all_definitions, merge(d, (from_item = false,)))
    end
    for d in added
        push!(all_definitions, merge(d, (from_item = true,)))
    end
    print_definitions(all_definitions)
    return merge(basics, (definitions = all_definitions,))
end
