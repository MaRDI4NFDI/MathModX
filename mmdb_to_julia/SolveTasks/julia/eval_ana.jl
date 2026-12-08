using Symbolics
using ModelingToolkit
using Plots

# helpers shared with the IVP branch (plotting, safe_symbol, ...)
include("helpers_plot.jl")
include("latex_to_julia.jl")



# ===============================
# Evaluate an analytical solution
# in ONE or in TWO dimensions
# ===============================

function evaluate_solution(
    task_label::String,
    task_qid::String,
    parameters::Vector{<:NamedTuple},
    constants::Vector{<:NamedTuple},
    inputs::Vector{<:NamedTuple},
    outputs::Vector{<:NamedTuple},
    constraints::Vector{<:NamedTuple},
    solutions::Vector{<:NamedTuple};
    definitions::Vector{<:NamedTuple} = NamedTuple[]
)
    global curve_plots_shown = 0

    # definitions of quantities (helpers_definitions.jl): used for symbols
    # that are neither parameter, constant, input nor output
    defs = definition_table(definitions)

    if isempty(solutions)
        println("No analytical solutions found; nothing to evaluate.")
        return String[]
    end

    if length(inputs) > 2
        println("Evaluation only possible for functions in 1d or in 2d")
        return String[]
    end

    # ------------------------------------------------------------
    # Build the MTK-tagged symbolic system: parameters get
    # @parameters (carrying their numeric value), inputs and
    # outputs get @variables (inputs also carry their [min,max]
    # range and point count). Everything is indexed by QID so it
    # can be matched against each solution's "symbol represents"
    # metadata below.
    # ------------------------------------------------------------

	# Parameters. Each parameter can now carry more than one numeric
	# value (param_value_lists), e.g. to sweep it across several values
	# for comparison curves. param_values keeps the FIRST value as a
	# plain scalar, used everywhere below exactly as before (role
	# resolution, symbolic printing, the default/single-curve case);
	# the multi-value sweep is handled separately, only in the 1D
	# curve-plotting branch further down.
    param_syms        = Dict{String,Num}()
    param_value_lists = Dict{String,Vector{Float64}}()
    param_values      = Dict{String,Union{Float64,Nothing}}()

    for par in parameters
        sym_name = safe_symbol(par.label)
        sym = only(@parameters $sym_name)
        param_syms[par.qid]        = sym
        param_value_lists[par.qid] = par.values
        param_values[par.qid]      = isempty(par.values) ? nothing : first(par.values)
    end

    # The (at most one) parameter with several values is swept to give
    # comparison curves; all other parameters have exactly one value.
    sweep_par = nothing
    for par in parameters
        if length(par.values) > 1
            sweep_par === nothing || error("Only one parameter may have several values.")
            sweep_par = par
        end
    end

	# Constants (tagged @constants, not @parameters). A missing value gets
	# a 0.0 placeholder symbolically; the real "no value" state is kept
	# in const_values.
    const_syms   = Dict{String,Num}()
    const_values = Dict{String,Union{Float64,Nothing}}()

    for con in constants
        con_value = isempty(con.values) ? nothing : first(con.values)
        sym_name = safe_symbol(con.label)
        sym = only(@constants $sym_name = (con_value === nothing ? 0.0 : con_value))
        const_syms[con.qid]   = sym
        const_values[con.qid] = con_value
    end

	# Input variables
    input_syms   = Dict{String,Num}()
    input_ranges = Dict{String,Union{Tuple{Float64,Float64,Int},Nothing}}()

    for inp in inputs
        sym_name = safe_symbol(inp.label)
        sym = only(@variables $sym_name)
        input_syms[inp.qid] = sym
        input_ranges[inp.qid] = inp.min === nothing ?
            nothing : (inp.min, inp.max, inp.n_values)
    end

	# Output variables
    output_syms = Dict{String,Num}()

    for out in outputs
        sym_name = safe_symbol(out.label)
        sym = only(@variables $sym_name)
        output_syms[out.qid] = sym
    end

	# Print everything to the console (informational -- commented out)
    # println()
    # println("=== Symbolic system ===")
    # println("Parameters (@parameters):")
    # for par in parameters
    #     vals = param_value_lists[par.qid]
    #     println(
    #         "  ", param_syms[par.qid], " = ", isempty(vals) ? "<no value>" : join(vals, ", "),
    #         "  (", par.label, ", ", par.qid, ")"
    #     )
    # end
    # println("Input variables (@variables):")
    # for inp in inputs
    #     range = input_ranges[inp.qid]
    #     range_str = range === nothing ?
    #         "<no range>" : string("[", range[1], ", ", range[2], "], n=", range[3])
    #     println("  ", input_syms[inp.qid], " in ", range_str, "  (", inp.label, ", ", inp.qid, ")")
    # end
    # println("Output variables (@variables):")
    # for out in outputs
    #     println("  ", output_syms[out.qid], "  (", out.label, ", ", out.qid, ")")
    # end
    # println()

    # ------------------------------------------------------------
    # Which inputs actually have a range to build a grid over, in
    # a fixed order (this order defines "axis 1", "axis 2", ...).
    # ------------------------------------------------------------
    varying_inputs = [inp for inp in inputs if input_ranges[inp.qid] !== nothing]
    varying_input_qids   = [inp.qid   for inp in varying_inputs]
    varying_input_labels = [inp.label for inp in varying_inputs]

    # Several values per parameter are only supported for curve plots
    # (one varying input), not for heat maps.
    if sweep_par !== nothing && length(varying_inputs) != 1
        error(
            "Parameter \"", sweep_par.label, "\" (", sweep_par.qid, ") has several values, ",
            "which is only supported for curve plots (one varying input), not for ",
            length(varying_inputs), " varying input(s)."
        )
    end

    output_labels = Dict(out.qid => out.label for out in outputs)

    if length(varying_input_qids) != length(inputs)
        println("Warning: some input variables have no specified range -- cannot build a grid for them.")
    end
    if isempty(varying_inputs)
        println("No input variable with a range; nothing to plot.")
        return String[]
    end

    axis_ranges = Tuple(
        range(input_ranges[qid][1], input_ranges[qid][2], input_ranges[qid][3])
        for qid in varying_input_qids
    )

    # ------------------------------------------------------------
    # Constraints (inequalities restricting the computational domain,
    # e.g. x^2+y^2 > a^2 outside a hole): resolve each one's symbols
    # to roles exactly like a solution's. Grid points where any
    # constraint is violated are left out (set to NaN) below. Having no
    # constraints is the default and needs no message; one that cannot
    # be resolved does.
    # ------------------------------------------------------------
    resolved_constraints = Any[]
    for con in constraints
        con_roles, con_reason = resolve_roles(con, param_values, const_values, varying_input_qids, output_syms, defs)
        if con_roles === nothing
            println("Warning: constraint ", con.label, " (", qid_text(con.qid), ") ignored: ", con_reason)
            continue
        end
        push!(resolved_constraints, (con.compiled_function, con_roles, [s.represents_qid for s in con.symbols]))
    end

    # ------------------------------------------------------------
    # Pre-pass: figure out which solution is the LAST one that will
    # actually produce a plot, so its prompt can say "finish"
    # instead of "continue".
    # ------------------------------------------------------------
    plottable = [
        resolve_roles(sol, param_values, const_values, varying_input_qids, output_syms, defs)[1] !== nothing
        for sol in solutions
    ]
    last_plot_index = findlast(plottable)

    # ------------------------------------------------------------
    # Symbol used for each parameter (by QID), gathered from all
    # solutions' symbol lists, so plot annotations can show e.g.
    # "gravitational_acceleration : g = 9.81". Symbols go through
    # latex_to_julia so e.g. "\ell" becomes "ℓ" (GR's text renderer
    # chokes on a literal backslash).
    # ------------------------------------------------------------
    param_symbol_by_qid = Dict{String,String}()
    const_symbol_by_qid = Dict{String,String}()
    for s in Iterators.flatten((solutions, definitions)), symbol_info in s.symbols
        qid = symbol_info.represents_qid
        if qid !== nothing && haskey(param_values, qid) && !haskey(param_symbol_by_qid, qid)
            param_symbol_by_qid[qid] = latex_to_julia(symbol_info.symbol; verbose = false)
        elseif qid !== nothing && haskey(const_values, qid) && !haskey(const_symbol_by_qid, qid)
            const_symbol_by_qid[qid] = latex_to_julia(symbol_info.symbol; verbose = false)
        end
    end

    # ------------------------------------------------------------
    # For each solution with a compiled function, resolve every one
    # of its symbols to a role (parameter value, input axis, or
    # unused output placeholder) using the "symbol represents" QID
    # gathered by get_formulas.jl, evaluate the compiled function
    # over the full input grid, and plot the result:
    #   1D (one varying input)  -> curve plot
    #   2D (two varying inputs) -> heat map
    # ------------------------------------------------------------
    results = NamedTuple[]

    graphics_dir = task_graphics_dir(task_label, task_qid, "ana")
    mkpath(graphics_dir)

    # ------------------------------------------------------------
    # Parameter sweep, 1D: if several solutions (= several output
    # quantities) use the swept parameter, there is one plot per
    # parameter value, with the curves of all these output quantities
    # together. (With only one such solution, its curves for the
    # different values stay together in one plot, see below.)
    # ------------------------------------------------------------
    handled = falses(length(solutions))
    sweep_idx = Int[]
    if length(axis_ranges) == 1 && sweep_par !== nothing
        for (i, sol) in enumerate(solutions)
            plottable[i] || continue
            uses_parameter(sol, sweep_par.qid, defs) && push!(sweep_idx, i)
        end
    end

    if length(sweep_idx) >= 2
        handled[sweep_idx] .= true
        others_remain = any(i -> plottable[i] && !handled[i], eachindex(solutions))
        gtitle(text, sym) = isempty(sym) ? text : string(text, " : ", sym)
        palette = Plots.palette(:default)
        grid = Iterators.product(axis_ranges...)
        xs_axis = collect(axis_ranges[1])

        infos = []
        for i in sweep_idx
            sol = solutions[i]
            roles, _ = resolve_roles(sol, param_values, const_values, varying_input_qids, output_syms, defs)
            out_idx = findfirst(r -> r[1] == :output, roles)
            out_qid = out_idx === nothing ? nothing : sol.symbols[out_idx].represents_qid
            out_label = out_qid === nothing ? sol.label : get(output_labels, out_qid, out_qid)
            out_sym = out_idx === nothing ? "" :
                latex_to_julia(sol.symbols[out_idx].symbol; verbose = false)
            p_idx = findfirst(s -> s.represents_qid == sweep_par.qid, sol.symbols)
            push!(infos, (sol = sol, roles = roles, label = gtitle(out_label, out_sym), p_idx = p_idx))
        end

        in_sym = ""
        for (idx, r) in enumerate(infos[1].roles)
            r[1] == :input && (in_sym = latex_to_julia(infos[1].sol.symbols[idx].symbol; verbose = false))
        end
        x_label = gtitle(varying_input_labels[1], in_sym)

        formula_row = use_latex_formulas ?
            tex_formula(join([string(info.sol.formula) for info in infos], ",\\quad ")) :
            join([haskey(info.sol, :converted_formula) && info.sol.converted_formula !== nothing ?
                  info.sol.converted_formula : string(info.sol.formula) for info in infos], ",   ")

        g_const_lines = [
            string(
                gtitle(string(const_syms[con.qid]), get(const_symbol_by_qid, con.qid, "")),
                " = ", const_values[con.qid] === nothing ? "<no value>" : const_values[con.qid]
            )
            for con in constants
        ]

        n_sweep = length(sweep_par.values)
        for (k, v) in enumerate(sweep_par.values)
            plt = plot(
                xlims = extrema(axis_ranges[1]),
                xlabel = x_label,
                guidefontsize = 8,
                legend = :topright,
                legendfontsize = 6,
                framestyle = :box,
                left_margin = 10Plots.mm,
                bottom_margin = 5Plots.mm,
                top_margin = 8Plots.mm
            )

            all_finite = Float64[]
            for (j, info) in enumerate(infos)
                these_roles = copy(info.roles)
                info.p_idx === nothing || (these_roles[info.p_idx] = (:parameter, v))
                ys = map(grid) do coords
                    if !constraints_hold(resolved_constraints, coords; sweep_qid = sweep_par.qid, sweep_value = v)
                        NaN
                    else
                        args = [resolve_arg(role, coords; sweep_qid = sweep_par.qid, sweep_value = v) for role in these_roles]
                        info.sol.compiled_function(args...)
                    end
                end
                append!(all_finite, filter(isfinite, ys))
                for (m, (xs, yv)) in enumerate(finite_segments(xs_axis, ys))
                    plot!(plt, xs, yv;
                          label = m == 1 ? info.label : "",
                          color = palette[mod1(j, length(palette))], lw = 2)
                end
            end

            if isempty(all_finite)
                println("Warning: ", sweep_par.label, " = ", v, ": no finite values on the grid ",
                        "(all points violate a constraint, or the formulas are non-finite); plot skipped.")
                continue
            end
            y_min, y_max = extrema(all_finite)
            ylo, yhi = padded_limits(y_min, y_max)
            plot!(plt, ylims = (ylo, yhi))
            x_min, x_max = extrema(axis_ranges[1])

            # parameters (the swept one with its current value) and constants
            # as small annotations in the lower right corner
            ann_lines = vcat(
                [
                    string(
                        gtitle(string(param_syms[par.qid]), get(param_symbol_by_qid, par.qid, "")),
                        " = ", par === sweep_par ? v : (isempty(par.values) ? "<no value>" : join(par.values, ", "))
                    )
                    for par in parameters
                ],
                g_const_lines
            )
            annotate_parameters!(
                plt, ann_lines,
                x_max - 0.03 * (x_max - x_min), y_min, 0.06 * (y_max - y_min)
            )

            plt = with_title_rows(plt, task_label, formula_row; figsize = (700, 680), branch = "ana")

            plot_filename = joinpath(graphics_dir, string(
                safe_symbol(task_label), "_", task_qid, "_",
                safe_symbol(sweep_par.label), "_", replace(string(v), "." => "p"), ".png"))
            savefig(plt, plot_filename)

            push!(results, (
                label = task_label, qid = task_qid, output_qid = nothing, output_label = nothing,
                axes = axis_ranges, values = nothing, plot_file = plot_filename
            ))

            flush(stdout)

            display(plt)
            gui()
            curve_plots_shown += 1

            if k < n_sweep || others_remain
                println("Press [ENTER] to continue")
                readline()
            end
        end
    end
    last_plot_index = findlast(i -> plottable[i] && !handled[i], eachindex(solutions))

    for (i, sol) in enumerate(solutions)
        # println("Evaluating: ", sol.label, " (", sol.qid, ")")  # informational
        handled[i] && continue

        roles, reason = resolve_roles(sol, param_values, const_values, varying_input_qids, output_syms, defs)

        if roles === nothing
            println("  Skipping: ", reason)
            continue
        end

        prompt = i == last_plot_index ? "Press [ENTER] to finish" : "Press [ENTER] to continue"

        output_role_idx = findfirst(r -> r[1] == :output, roles)
        if output_role_idx === nothing
            out_qid, out_label = nothing, nothing
            println("  Computes output: <could not determine>")
        else
            out_qid = sol.symbols[output_role_idx].represents_qid
            out_label = get(output_labels, out_qid, out_qid)
            # println("  Computes output: ", out_label, " (", out_qid, ")")  # informational
        end

        axis_label = out_label === nothing ? sol.label : out_label
        filename_qid = out_qid === nothing ? sol.qid : out_qid

        # Which LaTeX symbol (in THIS solution's formula) plays each role,
        # so axis labels can show "<label> : <symbol>". Symbols are run
        # through latex_to_julia (same as when the compiled function's
        # variables were created) so e.g. "\ell" becomes "ℓ" -- GR's text
        # renderer chokes on a literal backslash otherwise.
        output_symbol = output_role_idx === nothing ?
            "" : latex_to_julia(sol.symbols[output_role_idx].symbol; verbose = false)

        input_symbols_by_axis = Dict{Int,String}()
        for (idx, r) in enumerate(roles)
            if r[1] == :input
                input_symbols_by_axis[r[2]] = latex_to_julia(sol.symbols[idx].symbol; verbose = false)
            end
        end

        axis_title(text, sym) = isempty(sym) ? text : string(text, " : ", sym)

        grid = Iterators.product(axis_ranges...)

        values = map(grid) do coords
            if !constraints_hold(resolved_constraints, coords)
                NaN
            else
                args = [resolve_arg(role, coords) for role in roles]
                sol.compiled_function(args...)
            end
        end

        finite_values = filter(isfinite, values)
        n_nonfinite = length(values) - length(finite_values)

        if isempty(finite_values)
            println("  Evaluated on a grid of size ", size(values), "; all values are non-finite (NaN/Inf)")
        else
            # println("  Evaluated on a grid of size ", size(values),
            #         "; value range [", minimum(finite_values), ", ", maximum(finite_values), "]",
            #         n_nonfinite > 0 ? string(" (", n_nonfinite, " non-finite point(s) excluded, e.g. formula singularities)") : "")  # informational
        end

        # --------------------------------------------------------
        # Plot: curve for 1D, heat map for 2D
        # --------------------------------------------------------
        plot_filename = nothing

        # All parameters of the task (not just the ones this particular
        # solution's formula happens to use), as "<name> : <symbol> = <value>"
        # lines for small corner annotations in both plot types.
        param_lines = [
            string(
                axis_title(string(param_syms[par.qid]), get(param_symbol_by_qid, par.qid, "")),
                " = ", isempty(par.values) ? "<no value>" : join(par.values, ", ")
            )
            for par in parameters
        ]
        # One "<name> : <symbol> = <value(s)>" line per parameter (at most one
        # parameter has several values, see run_ana.jl). A swept parameter
        # is shown by the curve legend instead, see the 1D branch below.
        parameter_legend = isempty(param_lines) ? "" : join(param_lines, ",  ")
        param_line_list = param_lines

        const_lines = [
            string(
                axis_title(string(const_syms[con.qid]), get(const_symbol_by_qid, con.qid, "")),
                " = ", const_values[con.qid] === nothing ? "<no value>" : const_values[con.qid]
            )
            for con in constants
        ]

        formula_text = haskey(sol, :converted_formula) && sol.converted_formula !== nothing ?
            (use_latex_formulas ? tex_formula(sol.formula) : sol.converted_formula) : ""

        if length(axis_ranges) == 1
            # If this solution's formula actually uses the (only) parameter,
            # and that parameter has more than one value, plot one curve per
            # value instead of a single curve -- each a different color
            # (Plots' default palette cycling), labeled with its value.
            param_role_idx = sweep_par === nothing ? nothing :
                findfirst(s -> s.represents_qid == sweep_par.qid, sol.symbols)
            # the parameter may enter the formula directly or through a definition
            sweep_values = (sweep_par !== nothing && uses_parameter(sol, sweep_par.qid, defs)) ?
                sweep_par.values : Float64[]

            if length(sweep_values) > 1
                param_symbol_text = get(
                    param_symbol_by_qid, sweep_par.qid,
                    string(param_syms[sweep_par.qid])
                )

                plt = plot(
                    xlims = extrema(axis_ranges[1]),
                    xlabel = axis_title(varying_input_labels[1], get(input_symbols_by_axis, 1, "")),
                    ylabel = axis_title(axis_label, output_symbol),
                    guidefontsize = 8,
                    legend = :topright,
                    legendfontsize = 6,
                    legend_title = sweep_par.label,
                    legendtitlefontsize = 6,
                    framestyle = :box,
                    left_margin = 10Plots.mm,
                    bottom_margin = 5Plots.mm,
                    top_margin = 8Plots.mm
                )

                sweep_curve_values = Vector{Vector{Float64}}()
                curve_palette = Plots.palette(:default)
                for v in sweep_values
                    these_roles = copy(roles)
                    param_role_idx === nothing || (these_roles[param_role_idx] = (:parameter, v))
                    these_values = map(grid) do coords
                        if !constraints_hold(resolved_constraints, coords; sweep_qid = sweep_par.qid, sweep_value = v)
                            NaN
                        else
                            args = [resolve_arg(role, coords; sweep_qid = sweep_par.qid, sweep_value = v) for role in these_roles]
                            sol.compiled_function(args...)
                        end
                    end
                    push!(sweep_curve_values, these_values)
                    curve_color = curve_palette[mod1(length(sweep_curve_values), length(curve_palette))]
                    for (k, (xs, ys)) in enumerate(finite_segments(collect(axis_ranges[1]), these_values))
                        plot!(plt, xs, ys;
                              label = k == 1 ? string(param_symbol_text, "=", v) : "",
                              color = curve_color, lw = 2)
                    end
                end

                x_min, x_max = extrema(axis_ranges[1])
                # finite values only: constraint-masked points are NaN
                finite_all = filter(isfinite, vcat(sweep_curve_values...))
                if isempty(finite_all)
                    println("Warning: ", sol.label, " (", qid_text(sol.qid), "): no finite values on the grid ",
                            "(all points violate a constraint, or the formula is non-finite); plot skipped.")
                    continue
                end
                y_min, y_max = extrema(finite_all)
                ylo, yhi = padded_limits(y_min, y_max)
                plot!(plt, ylims = (ylo, yhi))
            else
                if isempty(finite_values)
                    println("Warning: ", sol.label, " (", qid_text(sol.qid), "): no finite values on the grid ",
                            "(all points violate a constraint, or the formula is non-finite); plot skipped.")
                    continue
                end
                # Plot only the finite points (constraint-masked points are
                # dropped, not passed as NaN) with explicit axis limits, so
                # Plots never has to autoscale around NaN.
                # Contiguous finite runs are drawn as separate pieces, so
                # a masked stretch shows up as a gap, not a bridging line.
                segments = finite_segments(collect(axis_ranges[1]), values)
                ylo, yhi = padded_limits(extrema(finite_values)...)
                plt = plot(
                    segments[1][1], segments[1][2];
                    xlims = extrema(axis_ranges[1]),
                    ylims = (ylo, yhi),
                    xlabel = axis_title(varying_input_labels[1], get(input_symbols_by_axis, 1, "")),
                    ylabel = axis_title(axis_label, output_symbol),
                    guidefontsize = 8,
                    label = "",
                    legend = false,
                    legendfontsize = 6,
                    framestyle = :box,
                    lw = 2,
                    left_margin = 10Plots.mm,
                    bottom_margin = 5Plots.mm,
                    top_margin = 8Plots.mm
                )
                for (xs, ys) in segments[2:end]
                    plot!(plt, xs, ys; label = "", color = Plots.palette(:default)[1], lw = 2)
                end

                x_min, x_max = extrema(axis_ranges[1])
                # finite values only: constraint-masked points are NaN
                y_min, y_max = extrema(finite_values)
            end

            # Parameters as small annotations stacked in the lower right corner
            # (a swept parameter is shown by the per-curve legend labels instead;
            # only the other, single-valued parameters are listed here)
            ann_lines = vcat(
                length(sweep_values) > 1 ?
                    [l for (par, l) in zip(parameters, param_line_list) if par !== sweep_par] :
                    param_line_list,
                const_lines
            )
            if !isempty(ann_lines)
                annotate_parameters!(
                    plt, ann_lines,
                    x_max - 0.03 * (x_max - x_min), y_min, 0.06 * (y_max - y_min)
                )
            end

            plt = with_title_rows(plt, sol.label, formula_text; figsize = (700, 680), branch = "ana")

            plot_filename = joinpath(graphics_dir, string(safe_symbol(sol.label), "_", sol.qid, ".png"))
            savefig(plt, plot_filename)
            # println("  Saved curve plot to: ", plot_filename)  # informational

            # flush this solution's printed text before its
            # figure is displayed, so the two stay together and in order.
            flush(stdout)

            display(plt)
            gui()
            curve_plots_shown += 1

            # more solutions of this task follow: wait before showing the next
            # one (after the last curve plot the caller pauses, see run_all_*.jl)
            if i != last_plot_index
                println(prompt)
                readline()
            end

        elseif length(axis_ranges) == 2
            # Square plotting area: aspect_ratio is (y-unit)/(x-unit) scale, so
            # using the ratio of the two ranges makes the axes box square
            # (identical to :equal when both ranges have the same length).
            x_span = maximum(axis_ranges[1]) - minimum(axis_ranges[1])
            y_span = maximum(axis_ranges[2]) - minimum(axis_ranges[2])
            square_ratio = (x_span > 0 && y_span > 0) ? x_span / y_span : :equal

            if isempty(finite_values)
                println("Warning: ", sol.label, " (", qid_text(sol.qid), "): no finite values on the grid ",
                        "(all points violate a constraint, or the formula is non-finite); plot skipped.")
                continue
            end

            plt = heatmap(
                axis_ranges[1], axis_ranges[2], values';
                aspect_ratio = square_ratio,
                xlabel = axis_title(varying_input_labels[1], get(input_symbols_by_axis, 1, "")),
                ylabel = axis_title(varying_input_labels[2], get(input_symbols_by_axis, 2, "")),
                colorbar_title = axis_title(axis_label, output_symbol),
                guidefontsize = 8,
                colorbar_titlefontsize = 8,
                color = :jet,
                framestyle = :box,
                right_margin = 12Plots.mm,
                left_margin = 5Plots.mm,
                top_margin = 8Plots.mm
            )

            x_min, x_max = extrema(axis_ranges[1])
            y_min, y_max = extrema(axis_ranges[2])

            # Parameters as small annotations stacked in the lower right
            # corner of the map, in data coordinates of the two axes.
            heat_lines = vcat(param_lines, const_lines)
            if !isempty(heat_lines)
                annotate_parameters!(
                    plt, heat_lines,
                    x_max - 0.03 * (x_max - x_min), y_min, 0.06 * (y_max - y_min)
                )
            end

            plt = with_title_rows(plt, sol.label, formula_text; figsize = (700, 680), branch = "ana")

            plot_filename = joinpath(graphics_dir, string(safe_symbol(sol.label), "_", sol.qid, ".png"))
            savefig(plt, plot_filename)
            # println("  Saved heat map to: ", plot_filename)  # informational

            # flush this solution's printed text before its
            # figure is displayed, so the two stay together and in order.
            flush(stdout)

            display(plt)
            gui()
            println(prompt)
            readline()
        end

        push!(results, (
            label       = sol.label,
            qid         = sol.qid,
            output_qid  = out_qid,
            output_label = out_label,
            axes        = axis_ranges,
            values      = values,
            plot_file   = plot_filename
        ))
    end
    # println()  # informational

    # the graphics files written (printed by compute_ana)
    return String[r.plot_file for r in results if r.plot_file !== nothing]

#    return (
#        param_syms    = param_syms,
#        param_values  = param_values,
#        input_syms    = input_syms,
#        input_ranges  = input_ranges,
#        output_syms   = output_syms,
#        results       = results
#    )
end

# ======================================================================
# True if the grid point `coords` satisfies every resolved constraint.
# Each entry is (predicate, roles), roles as from resolve_roles. If
# `sweep_qid`/`sweep_value` are given they replace the value of the
# :parameter role representing that parameter (used when sweeping it). Predicates are built with eval, so
# they are called via invokelatest.
# ======================================================================

function constraints_hold(resolved_constraints, coords; sweep_qid = nothing, sweep_value = nothing)
    for (predicate, roles, qids) in resolved_constraints
        args = [
            (sweep_qid !== nothing && roles[k][1] == :parameter && qids[k] == sweep_qid) ?
                sweep_value : resolve_arg(roles[k], coords; sweep_qid = sweep_qid, sweep_value = sweep_value)
            for k in eachindex(roles)
        ]
        Base.invokelatest(predicate, args...) === true || return false
    end
    return true
end


# Split (x, y) into runs of consecutive finite y values: a vector of
# (xs, ys) pairs. Plotting each run separately leaves a visible gap where
# points were masked (by a constraint) or are non-finite, without ever
# passing NaN to Plots.
function finite_segments(x, y)
    segments = Tuple{Vector{Float64},Vector{Float64}}[]
    xs, ys = Float64[], Float64[]
    for (xi, yi) in zip(x, y)
        if isfinite(yi)
            push!(xs, xi); push!(ys, yi)
        elseif !isempty(xs)
            push!(segments, (xs, ys)); xs, ys = Float64[], Float64[]
        end
    end
    isempty(xs) || push!(segments, (xs, ys))
    return segments
end

# y-limits with 5 % padding; a flat curve gets +-1 so the range is never empty.
function padded_limits(lo, hi)
    pad = hi > lo ? 0.05 * (hi - lo) : 1.0
    return (lo - pad, hi + pad)
end

# ======================================================================
# Resolve one compiled-function argument's numeric value, given the role
# assigned to it (:parameter / :constant carry the value itself,
# :input carries the axis index into `coords`, :output is an unused
# placeholder, :defined is a definition that is evaluated from its own
# roles). sweep_qid / sweep_value: while a parameter is swept, its current
# value is also used inside definitions.
# ======================================================================

function resolve_arg(role, coords; sweep_qid = nothing, sweep_value = nothing)
    kind, payload = role
    (kind == :parameter || kind == :constant) && return payload
    kind == :input && return coords[payload]
    if kind == :defined
        args = [
            (sweep_qid !== nothing && payload.qids[k] == sweep_qid && payload.roles[k][1] == :parameter) ?
                sweep_value :
                resolve_arg(payload.roles[k], coords; sweep_qid = sweep_qid, sweep_value = sweep_value)
            for k in eachindex(payload.roles)
        ]
        return Base.invokelatest(payload.compiled_function, args...)
    end
    return 0.0  # :output -- the LHS symbol itself, unused by the RHS
end

# ======================================================================
# True if the parameter `qid` enters the formula `sol`, directly or through
# the definitions of its symbols.
# ======================================================================

function uses_parameter(sol, qid, defs, visiting = String[])
    for s in sol.symbols
        q = s.represents_qid
        q === nothing && continue
        q == qid && return true
        if haskey(defs, q) && !(q in visiting)
            uses_parameter(defs[q], qid, defs, vcat(visiting, q)) && return true
        end
    end
    return false
end

# ======================================================================
# Resolve every symbol of one solution to a role (:parameter or
# :constant with its value, :input with its axis index, :output as an
# unused placeholder, :defined for a quantity given by a definition), using
# each symbol's "symbol represents" QID.
#
# Returns (roles, nothing) on success, or (nothing, reason::String) if
# the solution can't be evaluated (missing compiled function, a symbol
# that doesn't resolve to anything known, or a parameter with
# no value).
# ======================================================================

function resolve_roles(sol, param_values, const_values, varying_input_qids, output_syms,
                       defs = Dict{String,Any}(), visiting = String[])
    if !haskey(sol, :compiled_function) || sol.compiled_function === nothing
        return nothing, "no compiled function available"
    end

    lhs_index = get(sol, :lhs_index, 0)   # a definition: the symbol it defines
    roles = Vector{Tuple{Symbol,Any}}(undef, length(sol.symbols))
    unresolved = String[]

    for (i, s) in enumerate(sol.symbols)
        qid = s.represents_qid

        if i == lhs_index
            roles[i] = (:output, nothing)
        elseif qid !== nothing && haskey(param_values, qid)
            roles[i] = (:parameter, param_values[qid])
        elseif qid !== nothing && haskey(const_values, qid)
            roles[i] = (:constant, const_values[qid])
        elseif qid !== nothing && qid in varying_input_qids
            axis = findfirst(==(qid), varying_input_qids)
            roles[i] = (:input, axis)
        elseif qid !== nothing && haskey(output_syms, qid)
            roles[i] = (:output, nothing)
        elseif qid !== nothing && haskey(defs, qid) && !(qid in visiting)
            def = defs[qid]
            sub_roles, sub_reason = resolve_roles(
                def, param_values, const_values, varying_input_qids, output_syms,
                defs, vcat(visiting, qid)
            )
            if sub_roles === nothing
                roles[i] = (:unknown, nothing)
                push!(unresolved, string(s.symbol, " (definition \"", def.label, "\": ", sub_reason, ")"))
            else
                roles[i] = (:defined, (
                    compiled_function = def.compiled_function,
                    qids = [t.represents_qid for t in def.symbols],
                    roles = sub_roles
                ))
            end
        else
            roles[i] = (:unknown, nothing)
            push!(unresolved, s.symbol)
        end
    end

    if !isempty(unresolved)
        return nothing, string(
            "could not resolve symbol(s) ", join(unresolved, ", "),
            isempty(visiting) ? " to a known parameter, constant, input, output or definition" : ""
        )
    end

    missing_values = [s.symbol for (s, r) in zip(sol.symbols, roles)
                       if (r[1] == :parameter || r[1] == :constant) && r[2] === nothing]
    if !isempty(missing_values)
        return nothing, string("parameter(s)/constant(s) ", join(missing_values, ", "), " have no numeric value")
    end

    return roles, nothing
end
