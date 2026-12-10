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
#     being initialised, the other symbols are parameters or constants (the
#     actual initial values) or time. A parameter in an initial condition
#     can be the one multi-valued (swept) parameter; a constant has one value
#   * the right-hand sides of the governing equations may contain parameters
#     (MTK parameters) and constants (inserted as plain numbers)
#   * several parameters are allowed; at most ONE of them may have several
#     values, which gives one solution per value (one color per value); the
#     state variables are drawn as vertically stacked plots sharing the time axis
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
    gov_list::Vector{<:NamedTuple};
    definitions::Vector{<:NamedTuple} = NamedTuple[]
)
    global curve_plots_shown = 0

    # definitions of quantities (helpers_definitions.jl): used for symbols
    # that are neither time, state variable, parameter nor constant
    defs = definition_table(definitions)
    if isempty(gov_list)
        println("No governing equations found; nothing to solve.")
        return String[]
    end
    for gov in gov_list
        if !haskey(gov, :compiled_function) || gov.compiled_function === nothing
            println("Governing equation ", gov.label, " (", qid_text(gov.qid), ") could not be compiled; nothing to solve.")
            return String[]
        end
    end
    for ic in ic_list
        if !haskey(ic, :compiled_function) || ic.compiled_function === nothing
            println("Initial condition ", ic.label, " (", qid_text(ic.qid), ") could not be compiled; nothing to solve.")
            return String[]
        end
    end

    # ---------------- time interval from the input variable -------------
    varying = [inp for inp in inputs if inp.min !== nothing]
    if length(varying) != 1
        println("An IVP needs exactly one input variable with a range (time); found ", length(varying), ".")
        return String[]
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

    # a definition can only be used if everything it needs is known
    known_leaf(q) = q == time_inp.qid || q in state_keys || q in param_qids || haskey(const_value, q)
    function check_definition(key)
        for leaf in definition_leaves(key, defs)
            known_leaf(leaf) || error("Definition \"", defs[key].label, "\" (", defs[key].qid,
                                      "): cannot resolve symbol ", leaf,
                                      " to time, a state variable, a parameter or a constant.")
        end
    end

    # the parameters / constants in a list of roles, also those a definition needs
    function leaf_ids(r)
        ids = Tuple{Symbol,String}[]
        for (kind, id) in r
            if kind == :defined
                for leaf in definition_leaves(id, defs)
                    leaf in param_qids && push!(ids, (:parameter, leaf))
                    haskey(const_value, leaf) && push!(ids, (:constant, leaf))
                end
            else
                push!(ids, (kind, id))
            end
        end
        return ids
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
            elseif qid !== nothing && haskey(defs, qid)
                check_definition(qid)
                push!(r, (:defined, qid))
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
    # time) or parameters -- the actual initial values.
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
            elseif qid !== nothing && haskey(defs, qid)
                check_definition(qid)
                push!(r, (:defined, qid))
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
    gov_param_qids = Set(id for r in roles for (kind, id) in leaf_ids(r) if kind == :parameter)
    ic_param_qids = Set(id for r in values(ic_roles) for (kind, id) in leaf_ids(r) if kind == :parameter)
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

    # the (at most one) parameter with several values: one solution and one
    # plot (with all state variables together) per value
    sweep_par = nothing
    for par in parameters
        if length(par.values) > 1
            sweep_par === nothing || error("Only one parameter may have several values.")
            sweep_par = par
        end
    end

    # symbolic expression of a defined quantity: its symbols are replaced by
    # time, state variables, parameters, constants or further definitions
    function defined_expr(key)
        d = defs[key]
        args = Any[]
        for (k, s) in enumerate(d.symbols)
            q = s.represents_qid
            if k == get(d, :lhs_index, 0)
                push!(args, 0.0)                    # the defined quantity itself, unused
            elseif q !== nothing && q == time_inp.qid
                push!(args, t)
            elseif state_key(s) in state_keys
                push!(args, state_syms[state_key(s)])
            elseif q !== nothing && haskey(param_syms, q)
                push!(args, param_syms[q])
            elseif q !== nothing && haskey(const_value, q)
                push!(args, const_value[q])
            elseif q !== nothing && haskey(defs, q)
                push!(args, defined_expr(q))
            else
                error("Definition \"", d.label, "\" (", d.qid, "): cannot resolve symbol ", s.symbol, ".")
            end
        end
        return Base.invokelatest(d.compiled_function, args...)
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
                elseif kind == :defined
                    push!(args, defined_expr(id))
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

    # ---------------- solve (one run per value of the swept parameter) ---
    # initial value of a state: evaluate its initial-condition formula for the
    # sweep value `pv` (nothing: no sweep)
    # numeric value of a defined quantity, for the sweep value `pv`
    function defined_value(key, pv)
        d = defs[key]
        args = Any[]
        for (k, s) in enumerate(d.symbols)
            q = s.represents_qid
            if k == get(d, :lhs_index, 0)
                push!(args, 0.0)                    # the defined quantity itself, unused
            elseif q !== nothing && q == time_inp.qid
                push!(args, t0)
            elseif q !== nothing && haskey(param_by_qid, q)
                par = param_by_qid[q]
                push!(args, par === sweep_par ? pv : first(par.values))
            elseif q !== nothing && haskey(const_value, q)
                push!(args, const_value[q])
            elseif q !== nothing && haskey(defs, q)
                push!(args, defined_value(q, pv))
            else
                error("Definition \"", d.label, "\" (", d.qid, ") cannot be used in an initial condition: symbol ", s.symbol, ".")
            end
        end
        return Float64(Base.invokelatest(d.compiled_function, args...))
    end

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
            elseif kind == :defined
                push!(args, defined_value(id, pv))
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

    for d in definitions, s in d.symbols
        s.represents_qid === nothing && continue
        haskey(sym_text, s.represents_qid) || (sym_text[s.represents_qid] = tex(s.symbol))
    end

    time_axis = string(time_inp.label,
        haskey(sym_text, time_inp.qid) ? string(" : ", sym_text[time_inp.qid]) : "")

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

    ic_ids = Set(id for r in values(ic_roles) for (kind, id) in leaf_ids(r) if kind == :parameter || kind == :constant)
    gov_const_ids = Set(id for r in roles for (kind, id) in leaf_ids(r) if kind == :constant)

    graphics_dir = task_graphics_dir(task_label, task_qid, "ivp")
    mkpath(graphics_dir)
    plot_files = String[]

    # ONE figure: the state variables (output quantities) are drawn as vertically
    # stacked plots that share the time axis. Colors are used for a parameter sweep
    # only: each value of the swept parameter has its own color (the same in all
    # plots); without a sweep every curve has the same color.
    palette = Plots.palette(:default)
    n_state = length(state_keys)
    sweep_sym = sweep_par === nothing ? "" : get(sym_text, sweep_par.qid, sweep_par.label)

    # Does the initial condition of a state depend on the swept parameter (a sweep
    # of initial values)? Then it differs from curve to curve and is not annotated:
    # the legend (swept value) tells it.
    ic_swept(key) = sweep_par !== nothing &&
        any(r -> r[1] == :parameter && r[2] == sweep_par.qid, leaf_ids(ic_roles[key]))

    # initial condition with its value, e.g. "X(0) = 990.0": the left-hand side of
    # the formula on the portal (converted to plain text; falls back to
    # "<symbol>(0)" if there is no converted formula), then the value
    function ic_text(key, pv)
        ic = ic_of_state[key]
        cond = haskey(ic, :converted_formula) && ic.converted_formula !== nothing ?
            String(strip(first(split(ic.converted_formula, "="; limit = 2)))) : ""
        if isempty(cond)
            st = ic.symbols[findfirst(s -> state_key(s) == key, ic.symbols)]
            cond = string(tex(st.symbol), "(0)")
        end
        return string(cond, " = ", initial_value(key, pv))
    end

    # y range of every plot: the data range, or the range given for the output
    # quantity on the portal (minimum and/or maximum value)
    panel_lims = Tuple{Float64,Float64}[]
    for (k, key) in enumerate(state_keys)
        finite_y = filter(isfinite, vcat((run.y[k] for run in runs)...))
        out_idx = findfirst(o -> o.qid == key, outputs)
        push!(panel_lims, output_ylims(padded_limits(extrema(finite_y)...),
                                       out_idx === nothing ? nothing : outputs[out_idx]))
    end

    panels = Any[]
    for (k, key) in enumerate(state_keys)
        is_last = k == n_state
        xaxis_kw = is_last ? NamedTuple() : (xformatter = _ -> "",)   # shared time axis
        pl = plot(
            xlabel = is_last ? time_axis : "", ylabel = haskey(sym_text, key) ? string(state_labels[k], " : ", sym_text[key]) : state_labels[k],
            xlims = (t0, t1), ylims = panel_lims[k],
            title = use_latex_formulas ? tex_formula(string(gov_list[k].formula)) :
                (haskey(gov_list[k], :converted_formula) && gov_list[k].converted_formula !== nothing ?
                    gov_list[k].converted_formula : string(gov_list[k].formula)),
            titlefontsize = formula_fontsize,
            guidefontsize = 8, legend = (sweep_par !== nothing && k == 1) ? :right : false,
            legendfontsize = 6,
            framestyle = :box, left_margin = 10Plots.mm, right_margin = 4Plots.mm,
            bottom_margin = is_last ? 5Plots.mm : 1Plots.mm,
            top_margin = k == 1 ? 4Plots.mm : 1Plots.mm;
            xaxis_kw...
        )
        for (m, run) in enumerate(runs)
            pv = run.parameter_value
            curve_color = pv === nothing ? palette[1] : palette[mod1(m, length(palette))]
            curve_label = pv === nothing ? "" : string(sweep_sym, "=", pv)
            plot!(pl, run.t, run.y[k]; label = curve_label, color = curve_color, lw = 2)
        end
        push!(panels, pl)
    end

    # Legend: only the swept parameter (in the first plot). Annotations: in the
    # upper right corner of every plot its initial condition (unless it depends on
    # the swept parameter, see above); in the lower right
    # corner of the last plot the parameters and constants that enter the governing
    # equations but are NOT part of an initial condition. A swept parameter is
    # shown by the legend.
    # "<label> : <symbol> = <value>", as in the analytical branch (the label as
    # written on the portal, with spaces)
    ann_name(label, qid) = haskey(sym_text, qid) ? string(label, " : ", sym_text[qid]) : label
    other_lines = String[]
    for con in constants
        con.qid in gov_const_ids || continue
        con.qid in ic_ids && continue
        push!(other_lines, string(ann_name(con.label, con.qid), " = ", const_value[con.qid]))
    end
    for par in parameters
        par.qid in gov_param_qids || continue
        par.qid in ic_ids && continue
        par === sweep_par && continue
        push!(other_lines, string(ann_name(par.label, par.qid), " = ", first(par.values)))
    end
    pv0 = sweep_par === nothing ? nothing : first(sweep_par.values)   # (initial values do not depend on the sweep here)
    x_right = t1 - 0.03 * (t1 - t0)
    for (k, key) in enumerate(state_keys)
        y_min, y_max = panel_lims[k]
        if !ic_swept(key)
            annotate!(panels[k], x_right, y_max - 0.05 * (y_max - y_min),
                      Plots.text(ic_text(key, pv0), 6, :right))
        end
        if k == n_state && !isempty(other_lines)
            annotate_parameters!(panels[k], other_lines, x_right, y_min, 0.06 * (y_max - y_min))
        end
    end

    # every plot has its own ODE as its title, so there is no common formula row
    fig = with_title_rows(panels, task_label, "";
                          figsize = n_state == 1 ? (700, 680) : a4_portrait_size(), branch = "ivp")

    plot_filename = joinpath(graphics_dir, string(safe_symbol(task_label), "_", task_qid, ".png"))
    save_figure(fig, plot_filename)
    push!(plot_files, plot_filename)

    flush(stdout)

    display(fig)
    gui()
    global curve_plots_shown = 1   # run_all_ivp.jl pauses for [ENTER] after the task

    # the graphics files written (printed by compute_ivp)
    return plot_files
end
