# =======================================================
# Code shared by solve_ana.jl and solve_ivp.jl: the portal API
# and the common first part of both workflows -- identify the
# computational task and read (and print) its parameters,
# constants, input variables and output variables.
# =======================================================
include("get_parameters.jl")
include("get_constants.jl")
include("get_inputs.jl")
include("get_outputs.jl")

# ==========================
# Using the API of MathModDB
# ==========================
const api = "https://portal.mardi4nfdi.de/w/api.php"

function read_task_basics(qid::String)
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

    return (
        label      = label,
        parameters = parameters,
        constants  = constants,
        inputs     = inputs,
        outputs    = outputs
    )
end
