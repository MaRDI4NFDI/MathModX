# =======================================================
# Write all settings and values of a run to a JSON file that is stored
# next to the graphics of the task:
#   graphics/<task label>_<task qid>/<branch>/<task label>_<task qid>_<branch>.json
# `branch` is "ana" or "ivp" (more branches may follow).
# =======================================================
using JSON3
using Dates

# Folder of the graphics and the settings file of a task and branch: one
# subfolder per branch ("ana", "ivp"), because the same task can be run in
# several branches.
task_graphics_dir(label::String, qid::String, branch::String) =
    joinpath("graphics", string(safe_symbol(label), "_", qid), branch)

# End of a run: first the folder, then the names of the graphics files and
# of the settings file (json_file === nothing: none was written).
function print_written_files(label::String, qid::String, branch::String, plot_files, json_file)
    printstyled("Output folder: "; color = :red)
    println(task_graphics_dir(label, qid, branch))
    for f in plot_files, ext in (".png", ".svg", ".pdf")   # see save_figure (helpers_plot.jl)
        file = splitext(f)[1] * ext
        isfile(file) || continue
        printstyled("Graphics file: "; color = :red)
        println(basename(file))
    end
    if json_file !== nothing
        printstyled("Settings file: "; color = :red)
        println(basename(json_file))
    end
end

# Convert values into something JSON can store, keeping the order of
# NamedTuple fields; compiled functions (not storable) are dropped.
json_safe(x::Nothing) = nothing
json_safe(x::Union{Bool,Number,AbstractString}) = x
json_safe(x::Symbol) = String(x)
json_safe(x::Function) = nothing
json_safe(x::AbstractVector) = Any[json_safe(v) for v in x]
json_safe(x::Tuple) = Any[json_safe(v) for v in x]
json_safe(x::AbstractDict) = Dict{String,Any}(string(k) => json_safe(v) for (k, v) in x if !(v isa Function))
function json_safe(x::NamedTuple)
    ks = Tuple(k for (k, v) in pairs(x) if !(v isa Function))
    return NamedTuple{ks}(Tuple(json_safe(x[k]) for k in ks))
end
json_safe(x) = string(x)

# basics:   result of read_task_basics
# formulas: NamedTuple of the formula lists of the branch,
#           e.g. (constraints = ..., analytical_solutions = ...)
function write_task_json(branch::String, basics, formulas::NamedTuple; interactive::Bool = false)
    qid = basics.task_qid
    graphics_dir = task_graphics_dir(basics.label, qid, branch)
    mkpath(graphics_dir)
    filename = joinpath(graphics_dir, string(safe_symbol(basics.label), "_", qid, "_", branch, ".json"))

    data = (
        branch = branch,
        task = (qid = qid, label = basics.label),
        created = string(Dates.now()),
        julia_version = string(VERSION),
        api = api,
        interactive = interactive,
        inputs = [
            merge(json_safe(inp), (origin = basics.origins.inputs[inp.qid],))
            for inp in basics.inputs
        ],
        parameters = [
            merge(json_safe(par), (origin = basics.origins.parameters[par.qid],))
            for par in basics.parameters
        ],
        constants = [
            (qid = con.qid, label = con.label, value = only(con.values),
             origin = con.from_item ? "constant item" : "task")
            for con in basics.constants
        ],
        outputs = json_safe(basics.outputs),
        definitions = json_safe(basics.definitions),
        formulas = json_safe(formulas),
        graphics_dir = graphics_dir
    )

    open(filename, "w") do io
        JSON3.pretty(io, data)
    end
    return filename
end
