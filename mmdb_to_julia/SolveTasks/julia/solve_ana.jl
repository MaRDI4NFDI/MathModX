# =======================================================
# Extract input variables, output variables, parameters,
# constant and formulas for analytical (=exact) solutions
# from a computational task available at the MaRDI portal
# 
# Examples
# =====================================================================
# include("solve_ana.jl") # read this file and define the functions
# solve_exact("Q6775627") # Kirsch plate-with-hole
# solve_exact("Q6830767") # rotating cylinders
# solve_exact("Q6821156") # determine frequency of a pendulum (small angle)
# solve_exact("Q6821442") # determine length of a pendulum (small angle)
# solve_exact("Q6821441") # determine period of a pendulum (small angle)
# solve_exact("Q6822174") # determine resonance of a pendulum (small angle, damped, driven)
# solve_exact("Q6822166") # determine amplitude of a pendulum (small angle, damped, driven)
# =====================================================================
include("get_parameters.jl")
include("get_constants.jl")
include("get_inputs.jl")
include("get_outputs.jl")
include("get_constraints.jl")
include("get_formulas_ana.jl")
include("latex_to_function.jl")
include("eval_ana.jl")

# ==========================
# Using the API of MathModDB
# ==========================
const api = "https://portal.mardi4nfdi.de/w/api.php"

function solve_exact(qid::String)
    println()
    println("API of MathModDB knowledge graph:")
    println("-> ", api)
    println()

    # ===============================
    # Identify the computational task
    # ===============================
    label = get(wb_get_labels(api, [qid]), qid, qid)
    println("Computational task (Q6534247): ")
    println("-> ", label, " (", qid, ")")
    println()

    # ====================
    # Get model parameters
    # ====================
    println("Model parameters (Q6480341):")
    parameters = get_parameters(api, qid)
    if isempty(parameters)
        println("-> none found")
    end
    for (i,par) in enumerate(parameters)
        println("$i: ", par.label, " (", par.qid, "): ",
                isempty(par.values) ? "<no value>" : join(par.values, ", "))
    end
    println()

    # Several parameters are allowed, but only ONE of them may have more
    # than one value (that one is swept to give comparison curves).
    multi_valued = [p for p in parameters if length(p.values) > 1]
    if length(multi_valued) > 1
        error(
            "Parameters ", join([string(p.label, " (", length(p.values), " values)") for p in multi_valued], ", "),
            " have more than one value; at most one parameter may have several values. ",
            "The others must have exactly one value."
        )
    end

    # =================
    # Get constants
    # =================
    println("Constants (Q6480317):")
    constants = get_constants(api, qid)
    if isempty(constants)
        println("-> none found")
    end
    for (i,con) in enumerate(constants)
        println("$i: ", con.label, " (", con.qid, "): ",
                isempty(con.values) ? "<no value>" : join(con.values, ", "))
    end
    println()

    for con in constants
        if length(con.values) > 1
            error(
                "Constant \"", con.label, "\" (", con.qid, ") has ", length(con.values),
                " numeric values (", join(con.values, ", "), "); constants must have exactly one value. ",
                "Multiple values are only supported for the model's (single) parameter."
            )
        end
    end

    # ===================
    # Get input variables
    # ===================
    println("Input variables (Q6480299):")
    inputs = get_inputs(api, qid)
    if isempty(inputs)
        println("-> none found")
    end
    for (i,inp) in enumerate(inputs)
        println("$i: ", inp.label, " (", inp.qid, "): [", inp.min, ", ", inp.max, "], n=", inp.n_values)
    end
    println()

    # ====================
    # Get output variables
    # ====================
    println("Output variables (Q6480295):")
    outputs = get_outputs(api, qid)
    if isempty(outputs)
        println("-> none found")
    end
    for (i,out) in enumerate(outputs)
        println("$i: ", out.label, " (", out.qid, ")" )
    end
    println()

    # ===========================================
    # Get constraints (inequalities restricting
    # the computational domain) and compile them
    # into true/false functions. Having none is
    # the default, so nothing is printed then.
    # ===========================================
    constraints = NamedTuple[]
    constraint_list = get_constraints(api, qid)
    if !isempty(constraint_list)
        println("Constraints (Q6534262):")
    end
    for (i, con) in enumerate(constraint_list)
        println("$i: ", con.label, " (", con.qid, ")")
        if con.formula === nothing
            println("  defining formula: <not found>")
        else
            println("  defining formula: ", con.formula)
        end
        if isempty(con.symbols)
            println("  symbols: <none found>")
        else
            println("  symbols:")
            for s in con.symbols
                represents_str = s.represents_label === nothing ?
                    "<not specified>" :
                    string(s.represents_label, " (", s.represents_qid, ")")
                println("    ", s.symbol, " -> ", represents_str)
            end
        end

        if con.formula === nothing || isempty(con.symbols)
            println("  (skipping compilation: formula or symbols missing)")
            continue
        end

        predicate = latex_to_predicate(con.formula, [s.symbol for s in con.symbols], con.label)
        push!(constraints, merge(con, (compiled_function = predicate,)))
    end
    if !isempty(constraint_list)
        println()
    end

    # ====================================
    # Get analytical solutions and convert 
	# them to (compilable) Julia functions
    # =====================================
    println("Analytical solutions (Q6775641):")
    solutions = get_solutions(api, qid)
    compiled_solutions = NamedTuple[]
    for (i,sol) in enumerate(solutions)
        println("$i: ", sol.label, " (", sol.qid, ")")
        if sol.formula === nothing
            println("  defining formula: <not found>")
        else
            println("  defining formula: ", sol.formula)
        end
        if isempty(sol.symbols)
            println("  symbols: <none found>")
        else
            println("  symbols:")
            for s in sol.symbols
                represents_str = s.represents_label === nothing ?
                    "<not specified>" :
                    string(s.represents_label, " (", s.represents_qid, ")")
                println("    ", s.symbol, " -> ", represents_str)
            end
        end

        if sol.formula === nothing || isempty(sol.symbols)
            println("  (skipping compilation: formula or symbols missing)")
            push!(compiled_solutions, sol)
            continue
        end

        symbol_names = [s.symbol for s in sol.symbols]
        compiled_function, _, converted_formula = latex_to_function(sol.formula, symbol_names, sol.label)
        push!(compiled_solutions, merge(sol, (compiled_function = compiled_function, converted_formula = converted_formula)))
    end
    solutions = compiled_solutions
    println()

    # ==========================================
    # Build the @parameters/@variables-tagged
    # system and evaluate each compiled solution
    # over the input grid
    # ==========================================
    evaluate_solution(
        label,
        qid,
        parameters,
        constants,
        inputs,
        outputs,
        constraints,
        solutions
    )

#    return (
#        label = label,
#        qid = qid,
#        parameters = parameters,
#        inputs = inputs,
#        outputs = outputs,
#        solutions = solutions
#    );
end
