# =======================================================
# Code shared by run_ana.jl and run_ivp.jl: the portal API
# and the common first part of both workflows -- identify the
# computational task and read (and print) its parameters,
# constants, input variables and output variables.
# =======================================================
include("get_parameters.jl")
include("get_inputs.jl")
include("get_outputs.jl")
include("get_formulas.jl")        # get_definitions
include("helpers_definitions.jl")

# ==========================
# Using the API of MathModDB
# ==========================
const api = "https://portal.mardi4nfdi.de/w/api.php"

# ------------------------------------------------------------
# Interactive mode, inputs: for every input variable that has a range,
# ask for minimum, maximum and number of values ([ENTER] accepts the
# default from the portal). For an input without a range on the portal
# a range can be entered; [ENTER] at "minimum" leaves it without one.
# ------------------------------------------------------------
function ask_input_values(inputs)
    isempty(inputs) && return inputs
    printstyled("Input variables: [ENTER] accepts the default from the portal, or type another value.\n"; color = :red)
    chosen = NamedTuple[]
    for inp in inputs
        println(inp.label)
        if inp.min === nothing
            println("  no range on the portal; enter minimum, maximum and number of values, or [ENTER] to leave it without a range")
            while true
                lo = ask_number("  minimum", nothing)
                if lo === nothing
                    push!(chosen, inp)
                    break
                end
                hi = ask_number("  maximum", nothing; required = true)
                n  = ask_number("  number of values", 63; integer = true, lower = 2)
                if lo < hi
                    push!(chosen, (label = inp.label, qid = inp.qid, min = lo, max = hi, n_values = Int(n)))
                    break
                end
                println("  the minimum must be smaller than the maximum, please try again")
            end
            continue
        end
        while true
            lo = ask_number("  minimum", inp.min)
            hi = ask_number("  maximum", inp.max)
            n  = ask_number("  number of values", inp.n_values; integer = true, lower = 2)
            if lo < hi
                push!(chosen, (label = inp.label, qid = inp.qid, min = lo, max = hi, n_values = Int(n)))
                break
            end
            println("  the minimum must be smaller than the maximum, please try again")
        end
    end
    println()
    return chosen
end

# Prompt for one number; [ENTER] returns the default.
# (default === nothing: no default; with required = true an answer is needed)
function ask_number(prompt::String, default; integer::Bool = false, lower::Real = -Inf, required::Bool = false)
    while true
        print(prompt, " (default: ", default === nothing ? "none" : default, "): ")
        answer = strip(readline())
        if isempty(answer)
            (required && default === nothing) || return default
            println("  a value is required")
            continue
        end
        value = tryparse(Float64, answer)
        if value === nothing
            println("  not a number, please try again")
        elseif integer && (value != round(value) || value < lower)
            println("  please enter an integer >= ", Int(lower))
        else
            return integer ? Int(value) : value
        end
    end
end

# ------------------------------------------------------------
# Interactive mode: for every parameter (not for constants) ask whether
# the default value(s) from the portal are accepted ([ENTER]) or another
# value should be used. Several values (separated by blanks, commas or
# semicolons) are only accepted if `allow_sweep` is true. Returns the
# parameters with the chosen values.
# ------------------------------------------------------------
function ask_parameter_values(parameters; allow_sweep::Bool)
    isempty(parameters) && return parameters
    printstyled("Parameter values: [ENTER] accepts the default from the portal, or type another value.\n"; color = :red)
    chosen = NamedTuple[]
    for par in parameters
        default = isempty(par.values) ? "<no value>" : join(par.values, ", ")
        values = par.values
        while true
            print(par.label, " (default: ", default, "): ")
            answer = strip(readline())
            isempty(answer) && break
            parts = filter(!isempty, split(answer, r"[\s,;]+"))
            parsed = tryparse.(Float64, parts)
            if any(isnothing, parsed)
                println("  not a number, please try again")
            elseif length(parsed) > 1 && !allow_sweep
                println("  only one value is allowed here, please try again")
            else
                values = sort(Float64.(parsed))   # ascending
                break
            end
        end
        push!(chosen, (label = par.label, qid = par.qid, values = values))
    end
    println()
    return chosen
end

# ------------------------------------------------------------
# Console listings of the task basics (used by read_task_basics and by
# rerun.jl, which prints the values stored in a settings file).
# ------------------------------------------------------------
function print_parameters(parameters; header::String = "Model parameters (")
    print_header(header, "Q6480341", "):")
    isempty(parameters) && println("-> none found")
    for (i,par) in enumerate(parameters)
        printstyled("$i: "; color = :red); println(par.label, " (", qid_text(par.qid), "): ",
                isempty(par.values) ? "<no value>" : join(par.values, ", "))
    end
    println()
end

function print_constants(constants)
    print_header("Model constants (", "Q6480317", "):")
    isempty(constants) && println("-> none found")
    for (i,con) in enumerate(constants)
        printstyled("$i: "; color = :red); print(con.label, " (", qid_text(con.qid), "): ",
                isempty(con.values) ? "<no value>" : join(con.values, ", "))
        con.from_item && printstyled("   [taken from the constant's own item]"; color = :yellow)
        println()
    end
    println()
end

function print_inputs(inputs; header::String = "Input variables (")
    print_header(header, "Q6480299", "):")
    isempty(inputs) && println("-> none found")
    for (i,inp) in enumerate(inputs)
        printstyled("$i: "; color = :red); println(inp.label, " (", qid_text(inp.qid), "): [", inp.min, ", ", inp.max, "], n=", inp.n_values)
    end
    println()
end

function print_outputs(outputs)
    print_header("Output variables (", "Q6480295", "):")
    isempty(outputs) && println("-> none found")
    for (i,out) in enumerate(outputs)
        printstyled("$i: "; color = :red); print(out.label, " (", qid_text(out.qid), ")")
        # optional range of the output (used as y range of the curve plots)
        lo, hi = get(out, :min, nothing), get(out, :max, nothing)
        (lo === nothing && hi === nothing) || print(": [", lo === nothing ? "-∞" : lo, ", ", hi === nothing ? "∞" : hi, "]")
        println()
    end
    println()
end

# Banner at the start of every run (run_ana, run_ivp and rerun)
# " (analytical solutions)" / " (initial value problems)" for the branch codes
# "ana" / "ivp" (also used in the header of the plots)
branch_suffix(branch::String) = branch == "ana" ? " (analytical solutions)" :
                                branch == "ivp" ? " (initial value problems)" : ""

function print_banner(branch::String = "")
    println()
    printstyled("MathModX: making mathematical models executable", branch_suffix(branch), "\n"; color = :green, bold = true)
end

function read_task_basics(qid::String; allow_sweep::Bool = false, ask_parameters::Bool = false, branch::String = "")
    print_banner(branch)
    println()
    printstyled("API of MathModDB knowledge graph:\n"; color = :red)
    println("-> ", api)
    println()

    # ===============================
    # Identify the computational task
    # ===============================
    label = get(wb_get_labels(api, [qid]), qid, qid)
    print_header("Computational task (", "Q6534247", "): ")
    println("-> ", label, " (", qid_text(qid), ")")
    println()

    # ====================
    # Get model parameters
    # ====================
    parameters = get_parameters(api, qid)
    portal_parameters = parameters
    print_parameters(parameters)

    if ask_parameters
        parameters = ask_parameter_values(parameters; allow_sweep = allow_sweep)
        print_parameters(parameters; header = "Model parameters used (")
    end

    # Several parameters are allowed, but only ONE of them may have more
    # than one value (that one is swept to give comparison curves).
    multi_valued = [p for p in parameters if length(p.values) > 1]
    if !allow_sweep && !isempty(multi_valued)
        error(
            "Parameters ", join([string(p.label, " (", length(p.values), " values)") for p in multi_valued], ", "),
            " have more than one value; this is only supported where a parameter sweep is allowed (allow_sweep = true)."
        )
    end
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
    constants = get_constants(api, qid)
    print_constants(constants)

    for con in constants
        if isempty(con.values)
            error(
                "Constant \"", con.label, "\" (", con.qid, ") has no numeric value, ",
                "neither in the computational task nor in the constant's own item."
            )
        end
        if length(con.values) > 1
            error(
                "Constant \"", con.label, "\" (", con.qid, ") has ", length(con.values),
                " numeric values (", join(con.values, ", "), "); constants must have exactly one value."
            )
        end
    end

    # ===================
    # Get input variables
    # ===================
    inputs = get_inputs(api, qid)
    portal_inputs = inputs
    print_inputs(inputs)

    if ask_parameters
        inputs = ask_input_values(inputs)
        print_inputs(inputs; header = "Input variables used (")
    end

    # ====================
    # Get output variables
    # ====================
    outputs = get_outputs(api, qid)
    print_outputs(outputs)

    # ===================================
    # Get definitions (of quantities that
    # are not given otherwise)
    # ===================================
    # (listed in the console later, together with the definitions found by the QID:
    # add_missing_definitions in helpers_definitions.jl, called by run_ana / run_ivp)
    definitions = get_definitions(api, qid)

    return (
        label      = label,
        task_qid   = qid,
        parameters = parameters,
        constants  = constants,
        origins    = (
            parameters = Dict(p.qid => (any(q -> q.qid == p.qid && q.values == p.values, portal_parameters) ? "portal" : "user") for p in parameters),
            inputs     = Dict(p.qid => (any(q -> q.qid == p.qid && (q.min, q.max, q.n_values) == (p.min, p.max, p.n_values), portal_inputs) ? "portal" : "user") for p in inputs)
        ),
        inputs     = inputs,
        outputs    = outputs,
        definitions = definitions
    )
end
