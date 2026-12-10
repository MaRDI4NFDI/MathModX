# =======================================================
# MathModX = Making MathModDB eXecutable (making the computational tasks of MathModDB executable)
# Extract input variables, output variables, parameters, constants,
# and formulas for analytical (=exact) solutions
# from a computational task available at the MaRDI portal
# 
# Examples
# =====================================================================
# include("run_ana.jl") # read this file and define the functions
# run_ana("Q6775627") # Kirsch plate-with-hole
# run_ana("Q6775627", true) # same, but ask for every parameter and input value
# run_ana("Q6821441") # determine period of a pendulum (small angle)
# run_ana("Q6821442") # determine length of a pendulum (small angle)
# run_ana("Q6822166") # determine amplitude of a pendulum (small angle, damped, driven)
# run_ana("Q6822174") # determine resonance of a pendulum (small angle, damped, driven)
# run_ana("Q6830767") # rotating cylinders
# run_ana("Q7401963") # free fall trajectory (vacuum)
# run_ana("Q7401964") # free fall trajectory (air drag)
# run_ana("Q7408944") # pseudo-first-order adsorption parameter estimation
# run_ana("Q7409061") # pseudo-second-order adsorption parameter estimation
# =====================================================================
include("helpers_task.jl")
include("helpers_json.jl")
include("get_formulas.jl")
include("latex_to_function.jl")
include("eval_ana.jl")

# Reads everything from the portal, then runs the analytical branch
# (compute_ana, below).
function run_ana(qid::String, ask_parameters::Bool = false)
    basics          = read_task_basics(qid; allow_sweep = true, ask_parameters = ask_parameters, branch = "ana")
    constraint_list = get_constraints(api, qid)
    solution_list   = get_formulas_ana(api, qid)
    basics          = add_missing_definitions(api, basics, constraint_list, solution_list)   # definitions not given in the task
    return compute_ana(basics, constraint_list, solution_list; interactive = ask_parameters)
end

# The part of the analytical branch that does NOT need the portal: it works
# on the task basics and formula lists, whether they come from the portal
# (run_ana(qid) above) or from a settings file (rerun in rerun.jl).
function compute_ana(basics, constraint_list, solution_list;
                 interactive::Bool = false, write_json::Bool = true)
    qid        = basics.task_qid
    label      = basics.label
    parameters = basics.parameters
    constants  = basics.constants
    inputs     = basics.inputs
    outputs    = basics.outputs

    # ===========================================
    # Get constraints (inequalities restricting
    # the computational domain) and compile them
    # into true/false functions. Having none is
    # the default, so nothing is printed then.
    # ===========================================
    constraints = NamedTuple[]
    if !isempty(constraint_list)
        print_header("Constraints (", "Q6534262", "):")
    end
    for (i, con) in enumerate(constraint_list)
        printstyled("$i: "; color = :red); println(con.label, " (", qid_text(con.qid), ")")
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
                    string(s.represents_label, " (", qid_text(s.represents_qid), ")")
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

    # ===========================================
    # Compile the definitions of quantities (read
    # and listed with the task basics); they are used
    # for symbols that are not given otherwise.
    # ===========================================
    definitions = compile_definitions(basics.definitions)

    # ====================================
    # Get analytical solutions and convert 
	# them to (compilable) Julia functions
    # =====================================
    print_header("Analytical solutions (", "Q6775641", "):")
    solutions = solution_list
    compiled_solutions = NamedTuple[]
    for (i,sol) in enumerate(solutions)
        printstyled("$i: "; color = :red); println(sol.label, " (", qid_text(sol.qid), ")")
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
                    string(s.represents_label, " (", qid_text(s.represents_qid), ")")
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
    plot_files = evaluate_solution(
        label,
        qid,
        parameters,
        constants,
        inputs,
        outputs,
        constraints,
        solutions;
        definitions = definitions
    )

    json_file = write_json ?
        write_task_json(
            "ana", basics,
            (constraints = constraints, analytical_solutions = solutions);
            interactive = interactive
        ) : nothing
    print_written_files(label, qid, "ana", plot_files, json_file)
    return nothing

#    return (
#        label = label,
#        qid = qid,
#        parameters = parameters,
#        inputs = inputs,
#        outputs = outputs,
#        solutions = solutions
#    );
end
