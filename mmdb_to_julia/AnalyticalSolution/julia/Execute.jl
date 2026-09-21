# =======================================================
# Extract input variables, output variables, 
# parameters and formulas for analytical solutions
# from a computational task available at the MaRDI portal
# 
# Examples
# ============================================
# include("Execute.jl")
# execute("Q6775627"); nothing # Kirsch plate-with-hole
# execute("Q6830767"); nothing # rotating cylinders
# execute("Q6821156"); nothing # determine frequency of a pendulum (small angle)
# execute("Q6821442"); nothing # determine length of a pendulum (small angle)
# =======================================================
include("get_parameters.jl")
include("get_inputs.jl")
include("get_outputs.jl")
include("get_solutions.jl")
include("latex_to_function.jl")
include("evaluate_1d.jl")
include("evaluate_2d.jl")

# ==========================
# Using the API of MathModDB
# ==========================
const API = "https://portal.mardi4nfdi.de/w/api.php"

# =============================================
# Extract everything known about one of MaRDI's
# computational task, identified by its QID
# =============================================
function execute(qid::String)
    println()
    println("API of MathModDB:")
    println(API)
    println()

    # ===============================
    # Identify the computational task
    # ===============================
    label = get(wb_get_labels(API, [qid]), qid, qid)
    println("Computational task (Q6534247): ")
    println(label, " (", qid, ")")
    println()

    # ====================
    # Get model parameters
    # ====================
    println("Model parameters (Q6480341):")
    parameters = get_parameters(API, qid)
    for par in parameters
        println(par.label, " (", par.qid, "): ", par.value)
    end
    println()

    # ===================
    # Get input variables
    # ===================
    println("Input variables (Q6480299):")
    inputs = get_inputs(API, qid)
    for inp in inputs
        println(inp.label, " (", inp.qid, "): [", inp.min, ", ", inp.max, "], n=", inp.n_values)
    end
    println()

    # ====================
    # Get output variables
    # ====================
    println("Output variables (Q6480295):")
    outputs = get_outputs(API, qid)
    for out in outputs
        println(out.label, " (", out.qid, ")" )
    end
    println()

    # ====================================
    # Get analytical solutions and convert 
	# them to (compilable) Julia functions
    # =====================================
    println("Analytical solutions (Q6775641):")
    solutions = get_solutions(API, qid)
    compiled_solutions = NamedTuple[]
    for sol in solutions
        println(sol.label, " (", sol.qid, ")")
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
        compiled_function, _ = latex_to_function(sol.formula, symbol_names, sol.label)
        push!(compiled_solutions, merge(sol, (compiled_function = compiled_function,)))
		
		if length(inputs)==1
			evaluate_1d()
		elseif length(inputs)==2
			evaluate_2d()
		else
			println("NOT GOOD")
		end
		
    end
    solutions = compiled_solutions
    println()

    return (
        label = label,
        qid = qid,
        parameters = parameters,
        inputs = inputs,
        outputs = outputs,
        solutions = solutions
    );
end
