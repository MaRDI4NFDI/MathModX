# =======================================================
# MathModX = Making MathModDB eXecutable (making the computational tasks of MathModDB executable)
# Reproduce a previous calculation from its settings file (JSON, written
# at the end of every run_ana / run_ivp run, see helpers_json.jl).
#
# NOTHING is read from the portal: inputs, parameters, constants, outputs
# and formulas (with their symbols) all come from the file, so a re-run
# also works when the portal is down.
#
#   include("rerun.jl")
#   rerun("ivp", "Q7401964")    # branch code ("ana" or "ivp") and task QID
#   rerun("graphics/free_fall_trajectory_air_drag_Q7401964/ivp/free_fall_trajectory_air_drag_Q7401964.json")  # or the file itself
# =======================================================
using JSON3

include("run_ana.jl")
include("run_ivp.jl")

# ---- helpers: JSON values -> the tuples used by the code ----
_str(x) = x === nothing ? nothing : String(x)
_flt(x) = x === nothing ? nothing : Float64(x)

function _symbols(list)
    return NamedTuple[
        (
            symbol = String(s[:symbol]),
            represents_qid = _str(get(s, :represents_qid, nothing)),
            represents_label = _str(get(s, :represents_label, nothing))
        )
        for s in list
    ]
end

function _formulas(list)
    return NamedTuple[
        (
            label = String(f[:label]),
            qid = String(f[:qid]),
            formula = _str(get(f, :formula, nothing)),
            symbols = _symbols(get(f, :symbols, []))
        )
        for f in list
    ]
end

# the definitions, with the mark whether they were found by the QID of the quantity
function _definitions(list)
    return NamedTuple[
        merge(f, (from_item = get(r, :from_item, false) === true,))
        for (f, r) in zip(_formulas(list), list)
    ]
end

# Rebuild the same structure that read_task_basics returns.
function _basics(data)
    inputs = NamedTuple[
        (
            label = String(i[:label]), qid = String(i[:qid]),
            min = _flt(get(i, :min, nothing)), max = _flt(get(i, :max, nothing)),
            n_values = get(i, :n_values, nothing) === nothing ? nothing : Int(i[:n_values])
        )
        for i in data[:inputs]
    ]
    parameters = NamedTuple[
        (label = String(p[:label]), qid = String(p[:qid]), values = Float64[v for v in p[:values]])
        for p in data[:parameters]
    ]
    constants = NamedTuple[
        (
            label = String(c[:label]), qid = String(c[:qid]),
            values = [Float64(c[:value])],
            from_item = String(c[:origin]) == "constant item"
        )
        for c in data[:constants]
    ]
    outputs = NamedTuple[
        (label = String(o[:label]), qid = String(o[:qid]),
         min = _flt(get(o, :min, nothing)), max = _flt(get(o, :max, nothing)))
        for o in data[:outputs]
    ]
    return (
        label = String(data[:task][:label]),
        task_qid = String(data[:task][:qid]),
        parameters = parameters,
        constants = constants,
        origins = (
            parameters = Dict(String(p[:qid]) => String(p[:origin]) for p in data[:parameters]),
            inputs = Dict(String(i[:qid]) => String(i[:origin]) for i in data[:inputs])
        ),
        inputs = inputs,
        outputs = outputs,
        definitions = _definitions(get(data, :definitions, []))
    )
end

# rerun(branch, qid): find the settings file of the task in the graphics folder
function rerun(branch::String, qid::String)
    branch in ("ana", "ivp") || error("Unknown branch \"", branch, "\"; use \"ana\" or \"ivp\".")
    isdir("graphics") || error("Folder \"graphics\" not found in ", pwd(), "; no settings file for ", qid, ".")
    # file name <task>_<qid>.json (older runs: <task>_<qid>_<branch>.json)
    suffix = string("_", qid, ".json")
    old_suffix = string("_", qid, "_", branch, ".json")
    for dir in readdir("graphics"; join = true)
        isdir(dir) && endswith(dir, string("_", qid)) || continue
        # the branch subfolder (graphics/<task>/<branch>/); older runs wrote the file into graphics/<task>/
        for folder in (joinpath(dir, branch), dir)
            isdir(folder) || continue
            for name in readdir(folder)
                if endswith(name, old_suffix) || (folder != dir && endswith(name, suffix))
                    return rerun(joinpath(folder, name))
                end
            end
        end
    end
    error("No settings file *", suffix, " found under graphics/. Run run_", branch, "(\"", qid, "\") first.")
end

# rerun(file): re-run from a given settings file
function rerun(file::String)
    isfile(file) || error("Settings file not found: ", file)
    data = JSON3.read(read(file, String))

    branch = String(data[:branch])
    basics = _basics(data)

    print_banner(branch)
    println()
    printstyled("Re-run from settings file (no access to the portal):\n"; color = :red)
    println("-> ", file)
    println("-> branch: ", branch, ", written ", data[:created])
    println()
    print_header("Computational task (", "Q6534247", "): ")
    println("-> ", basics.label, " (", qid_text(basics.task_qid), ")")
    println()
    print_parameters(basics.parameters)
    print_constants(basics.constants)
    print_inputs(basics.inputs)
    print_outputs(basics.outputs)
    print_definitions(basics.definitions)

    formulas = data[:formulas]
    if branch == "ana"
        return compute_ana(
            basics, _formulas(get(formulas, :constraints, [])), _formulas(get(formulas, :analytical_solutions, []));
            interactive = false, write_json = false
        )
    elseif branch == "ivp"
        return compute_ivp(
            basics, _formulas(get(formulas, :initial_conditions, [])), _formulas(get(formulas, :governing_equations, []));
            interactive = false, write_json = false
        )
    else
        error("Unknown branch \"", branch, "\" in ", file)
    end
end
