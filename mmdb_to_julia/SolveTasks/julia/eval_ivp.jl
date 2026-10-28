using Symbolics
using ModelingToolkit
using OrdinaryDiffEq
using Plots

# helpers shared with the analytical-solution branch
# (safe_symbol, with_title_rows, ...)
include("helpers_plot.jl")
include("latex_to_julia.jl")

# ======================================================================
# Solve an initial value problem (a set of coupled first-order ODEs)
# numerically with ModelingToolkit + OrdinaryDiffEq and plot the result.
#
#   * the independent variable (time) is the single input with a range;
#     its [min, max] and number of values give tspan and the output times
#   * each governing equation is a LaTeX equation like  \frac{dS}{dt} = -\beta S I
#     (compiled by latex_to_function); the symbol on the left-hand side
#     (here S) is the state variable of that ODE
#   * symbols of the governing equations are resolved through their
#     "symbol represents" QIDs: time, state variable, parameter, constant
#   * each initial condition is a formula such as S(0) = S_0 (role "initial
#     condition"); the symbol representing a state variable is the quantity
#     being initialised, the other symbols are parameters (the actual initial
#     values), constants or time. A parameter in an initial condition can be
#     the one multi-valued (swept) parameter
#   * several parameters are allowed; at most ONE of them may have several
#     values, which gives one solution per value
# ======================================================================

# --- helpers ----------------------------------------------------------

strip_tex(x::AbstractString) = replace(String(x), r"[\s{}]" => "")

# Find the state symbol of an ODE from the LaTeX left-hand side:
# \frac{dX}{dt} = ..., \frac{d}{dt}X = ..., \dot{X} = ..., X' = ...
# Returns the matching entry of `symbols`, or nothing.
function ode_state_symbol(formula::AbstractString, symbols)
    occursin("=", formula) || return nothing
    lhs = strip(first(split(formula, "="; limit = 2)))
    lhs = replace(lhs, r"\\mathrm\{([^}]*)\}" => s"\1")
    lhs = replace(lhs, r"\\[dt]frac" => "\\frac")

    name = nothing
    for pattern in (r"^\\frac\{\s*d\s*(.+)\}\{\s*d\s*[^{}]+\}$",
                    r"^\\frac\{\s*d\s*\}\{\s*d\s*[^{}]+\}\s*(.+)$",
                    r"^\\dot\{(.+)\}$",
                    r"^(.+)'$")
        m = match(pattern, lhs)
        if m !== nothing
            name = strip_tex(m.captures[1])
            break
        end
    end
    name === nothing && return nothing

    for s in symbols
        strip_tex(s.symbol) == name && return s
    end
    return nothing
end

state_key(s) = s.represents_qid === nothing ? string("sym:", s.symbol) : s.represents_qid

# --- main function ----------------------------------------------------

function evaluate_ivp(
    task_label::String,
    task_qid::String,
    parameters::Vector{<:NamedTuple},
    constants::Vector{<:NamedTuple},
    inputs::Vector{<:NamedTuple},
    outputs::Vector{<:NamedTuple},
    ic_list::Vector{<:NamedTuple},
    gov_list::Vector{<:NamedTuple}
)
    global curve_plots_shown = 0
    if isempty(gov_list)
        println("No governing equations found; nothing to solve.")
        return
    end
    for gov in gov_list
        if !haskey(gov, :compiled_function) || gov.compiled_function === nothing
            println("Governing equation ", gov.label, " (", qid_text(gov.qid), ") could not be compiled; nothing to solve.")
            return
        end
    end
    for ic in ic_list
        if !haskey(ic, :compiled_function) || ic.compiled_function === nothing
            println("Initial condition ", ic.label, " (", qid_text(ic.qid), ") could not be compiled; nothing to solve.")
            return
        end
    end

    # ---------------- time interval from the input variable -------------
    varying = [inp for inp in inputs if inp.min !== nothing]
    if length(varying) != 1
        println("An IVP needs exactly one input variable with a range (time); found ", length(varying), ".")
        return
    end
    time_inp = only(varying)
    t0, t1 = Float64(time_inp.min), Float64(time_inp.max)
    n_out = (time_inp.n_values === nothing || time_inp.n_values < 2) ? 200 : Int(time_inp.n_values)
    save_times = collect(range(t0, t1, length = n_out))

    # ---------------- state variables (one per ODE) ---------------------
    output_labels = Dict(out.qid => out.label for out in outputs)

    state_keys   = String[]
    state_labels = String[]
    for gov in gov_list
        s = ode_state_symbol(gov.formula, gov.symbols)
        if s === nothing
            error("Governing equation \"", gov.label, "\" (", gov.qid, "): cannot find the differentiated ",
                  "variable on the left-hand side of: ", gov.formula)
        end
        key = state_key(s)
        key in state_keys && error("Two ODEs for the same variable (", s.symbol, ").")
        push!(state_keys, key)
        push!(state_labels, get(output_labels, key,
              s.represents_label === nothing ? s.symbol : s.represents_label))
    end

    # ---------------- resolve the symbols of every governing equation ---
    param_qids = Set(par.qid for par in parameters)
    const_value = Dict{String,Float64}()
    for con in constants
        isempty(con.values) && error("Constant \"", con.label, "\" (", con.qid, ") has no numeric value.")
        const_value[con.qid] = first(con.values)
    end
    for par in parameters
        isempty(par.values) && error("Parameter \"", par.label, "\" (", par.qid, ") has no numeric value.")
    end

    roles = Vector{Vector{Tuple{Symbol,String}}}()
    for gov in gov_list
        r = Tuple{Symbol,String}[]
        for s in gov.symbols
            qid = s.represents_qid
            if qid !== nothing && qid == time_inp.qid
                push!(r, (:time, qid))
            elseif state_key(s) in state_keys
                push!(r, (:state, state_key(s)))
            elseif qid !== nothing && qid in param_qids
                push!(r, (:parameter, qid))
            elseif qid !== nothing && haskey(const_value, qid)
                push!(r, (:constant, qid))
            else
                error("Governing equation \"", gov.label, "\": cannot resolve symbol ", s.symbol,
                      " to time, a state variable, a parameter or a constant.")
            end
        end
        push!(roles, r)
    end

    # ---------------- initial conditions --------------------------------
    # Each initial condition is a formula such as S(0) = S_0. The symbol that
    # represents a state variable is the quantity being initialised (its
    # value is irrelevant here); the other symbols are time (-> the initial
    # time), constants, or parameters -- the actual initial values.
    ic_roles = Dict{String,Vector{Tuple{Symbol,String}}}()
    ic_of_state = Dict{String,Any}()
    for ic in ic_list
        r = Tuple{Symbol,String}[]
        keys_in_ic = String[]
        for s in ic.symbols
            qid = s.represents_qid
            if state_key(s) in state_keys
                push!(r, (:state, state_key(s)))
                push!(keys_in_ic, state_key(s))
            elseif qid !== nothing && qid == time_inp.qid
                push!(r, (:time, qid))
            elseif qid !== nothing && qid in param_qids
                push!(r, (:parameter, qid))
            elseif qid !== nothing && haskey(const_value, qid)
                push!(r, (:constant, qid))
            else
                error("Initial condition \"", ic.label, "\": cannot resolve symbol ", s.symbol,
                      " to a state variable, time, a parameter or a constant.")
            end
        end
        key = unique(keys_in_ic)
        length(key) == 1 || error("Initial condition \"", ic.label, "\" (", ic.qid, "): expected exactly one ",
                                  "state variable among its symbols, found ", length(key), ".")
        haskey(ic_of_state, only(key)) && error("Two initial conditions for the same variable (", ic.label, ").")
        ic_of_state[only(key)] = ic
        ic_roles[only(key)] = r
    end
    for (key, lab) in zip(state_keys, state_labels)
        haskey(ic_of_state, key) || error("No initial condition found for \"", lab, "\"; available: ",
                                          join([ic.label for ic in ic_list], "; "))
    end

    # ---------------- symbolic MTK objects ------------------------------
    @independent_variables t
    D = Differential(t)

    state_syms = Dict{String,Any}()
    for (key, lab) in zip(state_keys, state_labels)
        name = safe_symbol(lab)
        state_syms[key] = only(@variables $name(t))
    end

    # Parameters are either used in a governing equation (-> MTK parameter) or
    # in an initial condition (-> they give the initial value). MTK rejects
    # values for parameters it does not contain, so any other parameter is
    # ignored.
    gov_param_qids = Set(id for r in roles for (kind, id) in r if kind == :parameter)
    ic_param_qids = Set(id for r in values(ic_roles) for (kind, id) in r if kind == :parameter)
    used_param_qids = union(gov_param_qids, ic_param_qids)
    unused = [par.label for par in parameters if !(par.qid in used_param_qids)]
    isempty(unused) || println("Note: parameter(s) used neither in a governing equation nor in an initial condition are ignored: ", join(unused, ", "))
    parameters = [par for par in parameters if par.qid in used_param_qids]
    param_by_qid = Dict(par.qid => par for par in parameters)

    param_syms = Dict{String,Any}()
    for par in parameters
        par.qid in gov_param_qids || continue
        pname = safe_symbol(par.label)
        param_syms[par.qid] = only(@parameters $pname)
    end

    # the (at most one) parameter with several values: one solution per value
    sweep_par = nothing
    for par in parameters
        if length(par.values) > 1
            sweep_par === nothing || error("Only one parameter may have several values.")
            sweep_par = par
        end
    end

    function build_equations()
        eqs = Equation[]
        for (k, gov) in enumerate(gov_list)
            args = Any[]
            for r in roles[k]
                kind, id = r
                if kind == :time
                    push!(args, t)
                elseif kind == :state
                    push!(args, state_syms[id])
                elseif kind == :parameter
                    push!(args, param_syms[id])
                else
                    push!(args, const_value[id])
                end
            end
            rhs_expr = Base.invokelatest(gov.compiled_function, args...)
            push!(eqs, D(state_syms[state_keys[k]]) ~ rhs_expr)
        end
        return eqs
    end

    eqs = build_equations()
    # println("ODE system (", length(eqs), " equation(s)):")
    # for eq in eqs
    #     println("  ", eq)
    # end
    # println()

    # ---------------- solve (one run per parameter value) ---------------
    # initial value of a state: evaluate its initial-condition formula for the
    # sweep value `pv` (nothing: no sweep)
    function initial_value(key, pv)
        ic = ic_of_state[key]
        args = Any[]
        for (kind, id) in ic_roles[key]
            if kind == :state
                push!(args, 0.0)                     # the quantity being initialised
            elseif kind == :time
                push!(args, t0)
            elseif kind == :constant
                push!(args, const_value[id])
            else
                par = param_by_qid[id]
                push!(args, par === sweep_par ? pv : first(par.values))
            end
        end
        return Float64(Base.invokelatest(ic.compiled_function, args...))
    end

    param_values = sweep_par === nothing ? Union{Float64,Nothing}[nothing] : sweep_par.values
    new_mtk = isdefined(ModelingToolkit, :mtkcompile)   # MTK >= 10 ?

    runs = NamedTuple[]
    for (j, pv) in enumerate(param_values)
        sys_name = Symbol("ivp_", j)
        sys = new_mtk ?
            ModelingToolkit.System(eqs, t; name = sys_name) :
            ModelingToolkit.ODESystem(eqs, t; name = sys_name)
        sys = new_mtk ? ModelingToolkit.mtkcompile(sys) : ModelingToolkit.structural_simplify(sys)

        u0 = [state_syms[k] => initial_value(k, pv) for k in state_keys]
        pm = Pair[param_syms[par.qid] => (par === sweep_par ? pv : first(par.values))
                  for par in parameters if par.qid in gov_param_qids]

        prob = new_mtk ?
            ODEProblem(sys, vcat(u0, pm), (t0, t1)) :
            ODEProblem(sys, u0, (t0, t1), pm)

        sol = solve(prob, Tsit5(); saveat = save_times)
        if !SciMLBase.successful_retcode(sol)
            println("Warning: solver returned ", sol.retcode, pv === nothing ? "" : string(" for parameter value ", pv))
        end

        push!(runs, (
            parameter_value = pv,
            t = collect(sol.t),
            y = [collect(sol[state_syms[k]]) for k in state_keys]
        ))
    end

    # ---------------- plotting ------------------------------------------
    # LaTeX symbols as shown in the plot (backslash-free, see eval_ana.jl)
    tex(s) = latex_to_julia(s; verbose = false)
    sym_text = Dict{String,String}()
    for (k, gov) in enumerate(gov_list), (s, r) in zip(gov.symbols, roles[k])
        haskey(sym_text, r[2]) || (sym_text[r[2]] = tex(s.symbol))
    end
    for (key, ic) in ic_of_state, (s, r) in zip(ic.symbols, ic_roles[key])
        haskey(sym_text, r[2]) || (sym_text[r[2]] = tex(s.symbol))
    end

    time_axis = string(time_inp.label,
        haskey(sym_text, time_inp.qid) ? string(" : ", sym_text[time_inp.qid]) : "")

    # Constants: small annotations in the lower right corner of the plot
    # (as in eval_ana.jl), "<name> : <symbol> = <value>"
    const_lines = [
        string(
            safe_symbol(con.label),
            haskey(sym_text, con.qid) ? string(" : ", sym_text[con.qid]) : "",
            " = ", const_value[con.qid]
        )
        for con in constants
    ]

    # single-valued parameters join the constants in the corner
    for par in parameters
        par === sweep_par && continue
        par.qid in gov_param_qids || continue
        push!(const_lines, string(get(sym_text, par.qid, par.label), " = ", first(par.values)))
    end
    # Initial conditions go into the legend, next to the output labels
    # (a swept initial value is shown in the sweep legend instead).
    legend_labels = String[]
    for (k, key) in enumerate(state_keys)
        if sweep_par !== nothing && any(r -> r == (:parameter, sweep_par.qid), ic_roles[key])
            push!(legend_labels, state_labels[k])
        else
            # the initial condition exactly as written on the portal (converted
            # to plain text, e.g. "X(0) = X_0"), followed by the resulting
            # value, so a different symbol than in the governing equation shows
            # up; fall back to "<symbol>(0)" if there is no converted formula
            ic = ic_of_state[key]
            cond = haskey(ic, :converted_formula) && ic.converted_formula !== nothing ?
                replace(strip(ic.converted_formula), "=" => " = ") : ""
            if isempty(cond)
                st = ic.symbols[findfirst(s -> state_key(s) == key, ic.symbols)]
                cond = string(tex(st.symbol), "(0)")
            end
            push!(legend_labels, string(state_labels[k], " : ", cond, " = ", initial_value(key, nothing)))
        end
    end
    # secondary title: the ODEs (converted formulas, as for analytical solutions)
    caption_plain = join(
        [haskey(gov, :converted_formula) && gov.converted_formula !== nothing ?
            gov.converted_formula : string(gov.formula) for gov in gov_list],
        ",   "
    )
    # typeset from the LaTeX source (see tex_formula in helpers_plot.jl)
    caption = use_latex_formulas ?
        tex_formula(join([string(gov.formula) for gov in gov_list], ",\\quad ")) :
        caption_plain

    if length(runs) == 1
        run = only(runs)
        plt = plot(
            xlabel = time_axis, xlims = (t0, t1),
            guidefontsize = 8, legend = :right, legendfontsize = 6,
            framestyle = :box, left_margin = 10Plots.mm,
            bottom_margin = 5Plots.mm, top_margin = 8Plots.mm
        )
        for (k, lab) in enumerate(state_labels)
            plot!(plt, run.t, run.y[k]; label = legend_labels[k], lw = 2)
        end
        if !isempty(const_lines)
            finite_y = filter(isfinite, vcat(run.y...))
            y_min, y_max = extrema(finite_y)
            annotate_parameters!(
                plt, const_lines,
                t1 - 0.03 * (t1 - t0), y_min, 0.06 * (y_max - y_min)
            )
        end
        plt = with_title_rows(plt, task_label, caption)
    else
        par_text = get(sym_text, sweep_par.qid, sweep_par.label)
        panels = []
        for (k, lab) in enumerate(state_labels)
            sp = plot(
                xlabel = k == length(state_labels) ? time_axis : "",
                ylabel = legend_labels[k], xlims = (t0, t1),
                guidefontsize = 7, legend = k == 1 ? :topright : false,
                legendfontsize = 6, framestyle = :box
            )
            for run in runs
                plot!(sp, run.t, run.y[k]; lw = 2, label = string(par_text, "=", run.parameter_value))
            end
            if k == length(state_labels) && !isempty(const_lines)
                finite_y = filter(isfinite, vcat((run.y[k] for run in runs)...))
                y_min, y_max = extrema(finite_y)
                annotate_parameters!(
                    sp, const_lines,
                    t1 - 0.03 * (t1 - t0), y_min, 0.06 * (y_max - y_min)
                )
            end
            push!(panels, sp)
        end
        plt = plot(panels...; layout = (length(panels), 1), size = (700, 260 * length(panels)))
        plt = with_title_rows(plt, task_label, caption; figsize = (700, 260 * length(panels) + 120))
    end

    graphics_dir = joinpath("graphics", string(safe_symbol(task_label), "_", task_qid))
    mkpath(graphics_dir)
    plot_filename = joinpath(graphics_dir, string(safe_symbol(task_label), "_", task_qid, ".png"))
    savefig(plt, plot_filename)

    try
        flush_captured_output()
    catch
    end

    display(plt)
    gui()
    global curve_plots_shown = 1   # run_all_ivp.jl pauses for [ENTER]

#    return (
#        states    = state_labels,
#        runs      = runs,
#        plot_file = plot_filename
#    )
    return nothing
end
