# =======================================================
# MathModX = Making MathModDB eXecutable (making the computational tasks of MathModDB executable)
# Extract input variables, output variables, parameters, constants,
# initial conditions and governing equations (the ODEs)
# from a computational task available at the MaRDI portal that
# corresponds to a (set of coupled) initial value problem(s)
# (IVP/s), i.e., a (set of coupled) ordinary differential
# equation(s) (ODE/s) with corresponding initial condition(s).
# The ODEs are then solved numerically (ModelingToolkit +
# OrdinaryDiffEq) and the solution is plotted.
# 
# Examples
# =====================================================================
# include("run_ivp.jl") # read this file and define the functions
# run_ivp("Q7395018")  # time evolution of the SIR model of epidemics
# run_ivp("Q7395018", true)  # same, but ask for every parameter and input value
# run_ivp("Q7401963") # free fall trajectory (vacuum)
# run_ivp("Q7401964") # free fall trajectory (air drag)
# =====================================================================
include("helpers_task.jl")
include("helpers_json.jl")
include("get_formulas.jl")
include("latex_to_function.jl")
include("eval_ivp.jl")

# Reads everything from the portal, then runs the IVP branch
# (compute_ivp, below).
function run_ivp(qid::String, ask_parameters::Bool = false)
    basics   = read_task_basics(qid; allow_sweep = true, ask_parameters = ask_parameters, branch = "ivp")
    ic_list  = get_values_ivp(api, qid)
    gov_list = get_formulas_ivp(api, qid)
    basics   = add_missing_definitions(api, basics, ic_list, gov_list)   # definitions not given in the task
    return compute_ivp(basics, ic_list, gov_list; interactive = ask_parameters)
end

# The part of the IVP branch that does NOT need the portal: it works on the
# task basics and formula lists, whether they come from the portal (run_ivp(qid) above)
# or from a settings file (rerun in rerun.jl).
function compute_ivp(basics, ic_list, gov_list;
                 interactive::Bool = false, write_json::Bool = true)
    qid        = basics.task_qid
    label      = basics.label
    parameters = basics.parameters
    constants  = basics.constants
    inputs     = basics.inputs
    outputs    = basics.outputs

    # ===========================================
    # Compile the definitions of quantities (read
    # and listed with the task basics); they are used
    # for symbols that are not given otherwise.
    # ===========================================
    definitions = compile_definitions(basics.definitions)

    # ==================================
    # Get initial conditions
    # ==================================
    print_header("Initial conditions (", "Q6534264", "):")
    if isempty(ic_list)
        println("-> none found")
    end
    compiled_ic = NamedTuple[]
    for (i, ic) in enumerate(ic_list)
        printstyled("$i: "; color = :red); println(ic.label, " (", qid_text(ic.qid), ")")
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
                    string(s.represents_label, " (", qid_text(s.represents_qid), ")")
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
    print_header("Governing equations (", "Q7270342", "):")
    if isempty(gov_list)
        println("-> none found")
    end
    compiled_gov = NamedTuple[]
    for (i, gov) in enumerate(gov_list)
        printstyled("$i: "; color = :red); println(gov.label, " (", qid_text(gov.qid), ")")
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
                    string(s.represents_label, " (", qid_text(s.represents_qid), ")")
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
    plot_files = evaluate_ivp(
        label,
        qid,
        parameters,
        constants,
        inputs,
        outputs,
        ic_list,
        gov_list;
        definitions = definitions
    )

    json_file = write_json ?
        write_task_json(
            "ivp", basics,
            (initial_conditions = ic_list, governing_equations = gov_list);
            interactive = interactive
        ) : nothing
    print_written_files(label, qid, "ivp", plot_files, json_file)
    return nothing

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
