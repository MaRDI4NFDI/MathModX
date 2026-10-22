# =======================================================
# Extract input variables, output variables, parameters,
# constants, initial conditions and governing equations (the ODEs)
# from a computational task available at the MaRDI portal that
# corresponds to a (set of coupled) initial value problem(s)
# (IVP/s), i.e., a (set of coupled) ordinary differential
# equation(s) (ODE/s) with corresponding initial condition(s).
# The ODEs are then solved numerically (ModelingToolkit +
# OrdinaryDiffEq) and the solution is plotted.
# 
# Examples
# =====================================================================
# include("solve_ivp.jl") # read this file and define the functions
# solve_ivp("Q7395018")  # time evolution of the SIR model of epidemics
# =====================================================================
include("get_parameters.jl")
include("get_constants.jl")
include("get_inputs.jl")
include("get_outputs.jl")
include("get_values_ivp.jl")
include("get_formulas_ivp.jl")
include("latex_to_function.jl")
include("eval_ivp.jl")

# ==========================
# Using the API of MathModDB
# ==========================
const api = "https://portal.mardi4nfdi.de/w/api.php"

function solve_ivp(qid::String)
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

    # ==================================
    # Get initial conditions
    # ==================================
    println("Initial conditions:")
    ic_list = get_values_ivp(api, qid)
    if isempty(ic_list)
        println("-> none found")
    end
    compiled_ic = NamedTuple[]
    for (i, ic) in enumerate(ic_list)
        println("$i: ", ic.label, " (", ic.qid, ")")
        if ic.formula === nothing
            println("  defining formula: <not found>")
        else
            println("  defining formula: ", ic.formula)
        end
        if isempty(ic.symbols)
            println("  symbols: <none found>")
        else
            println("  symbols:")
            for s in ic.symbols
                represents_str = s.represents_label === nothing ?
                    "<not specified>" :
                    string(s.represents_label, " (", s.represents_qid, ")")
                println("    ", s.symbol, " -> ", represents_str)
            end
        end

        if ic.formula === nothing || isempty(ic.symbols)
            println("  (skipping compilation: formula or symbols missing)")
            push!(compiled_ic, ic)
            continue
        end

        compiled_function, _, converted_formula =
            latex_to_function(ic.formula, [s.symbol for s in ic.symbols], ic.label)
        push!(compiled_ic, merge(ic, (compiled_function = compiled_function,
                                      converted_formula = converted_formula)))
    end
    ic_list = compiled_ic
    println()

    # ====================================
    # Get governing equations (the ODEs)
    # ====================================
    println("Governing equations (Q7270342):")
    gov_list = get_formulas_ivp(api, qid)
    if isempty(gov_list)
        println("-> none found")
    end
    compiled_gov = NamedTuple[]
    for (i, gov) in enumerate(gov_list)
        println("$i: ", gov.label, " (", gov.qid, ")")
        if gov.formula === nothing
            println("  defining formula: <not found>")
        else
            println("  defining formula: ", gov.formula)
        end
        if isempty(gov.symbols)
            println("  symbols: <none found>")
        else
            println("  symbols:")
            for s in gov.symbols
                represents_str = s.represents_label === nothing ?
                    "<not specified>" :
                    string(s.represents_label, " (", s.represents_qid, ")")
                println("    ", s.symbol, " -> ", represents_str)
            end
        end

        if gov.formula === nothing || isempty(gov.symbols)
            println("  (skipping compilation: formula or symbols missing)")
            push!(compiled_gov, gov)
            continue
        end

        compiled_function, _, converted_formula =
            latex_to_function(gov.formula, [s.symbol for s in gov.symbols], gov.label)
        push!(compiled_gov, merge(gov, (compiled_function = compiled_function,
                                        converted_formula = converted_formula)))
    end
    gov_list = compiled_gov
    println()

    # ============================================
    # Solve the ODE system numerically and plot it
    # ============================================
    evaluate_ivp(
        label,
        qid,
        parameters,
        constants,
        inputs,
        outputs,
        ic_list,
        gov_list
    )

#    return (
#        label = label,
#        qid = qid,
#        parameters = parameters,
#        inputs = inputs,
#        outputs = outputs,
#        initial_conditions = ic_list,
#        gov = gov_list
#    );
end
