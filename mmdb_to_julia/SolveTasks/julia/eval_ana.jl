using Symbolics
using ModelingToolkit
using Plots
using Dates
gr()
Plots.default(dpi = 300)  # export PNGs at a much higher resolution



# ===============================
# Evaluate an analytical solution
# in ONE or in TWO dimensions
# ===============================

# Number of curve plots (1D) displayed by the last call of
# evaluate_solution. Curve plots do not pause for [ENTER] themselves; the
# run_all_*.jl script pauses after the task if this is > 0. (Heat maps
# still pause after each plot.)
curve_plots_shown = 0

function evaluate_solution(
    task_label::String,
    task_qid::String,
    parameters::Vector{<:NamedTuple},
    constants::Vector{<:NamedTuple},
    inputs::Vector{<:NamedTuple},
    outputs::Vector{<:NamedTuple},
    constraints::Vector{<:NamedTuple},
    solutions::Vector{<:NamedTuple}
)
    global curve_plots_shown = 0

    if length(inputs) > 2
        println("Evaluation only possible for functions in 1d or in 2d")
        return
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

	# Constants (distinct from parameters: tagged @constants, not
	# @parameters). @constants requires an assigned value at creation
	# time, so a missing value gets a 0.0 placeholder symbolically --
	# the real "no value" state is tracked separately in const_values,
	# exactly like param_values does for parameters.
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
    # println("Constants (@constants):")
    # for con in constants
    #     val = const_values[con.qid]
    #     println(
    #         "  ", const_syms[con.qid], " = ", val === nothing ? "<no value>" : val,
    #         "  (", con.label, ", ", con.qid, ")"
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

    output_labels = Dict(out.qid => out.label for out in outputs)

    if length(varying_input_qids) != length(inputs)
        println("Warning: some input variables have no specified range -- cannot build a grid for them.")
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
        con_roles, con_reason = resolve_roles(con, param_values, const_values, varying_input_qids, output_syms)
        if con_roles === nothing
            println("Warning: constraint ", con.label, " (", con.qid, ") ignored: ", con_reason)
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
        resolve_roles(sol, param_values, const_values, varying_input_qids, output_syms)[1] !== nothing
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
    for s in solutions, symbol_info in s.symbols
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
    # gathered by get_formulas_ana.jl, evaluate the compiled function
    # over the full input grid, and plot the result:
    #   1D (one varying input)  -> curve plot
    #   2D (two varying inputs) -> heat map
    # ------------------------------------------------------------
    results = NamedTuple[]

    graphics_dir = joinpath("graphics", string(safe_symbol(task_label), "_", task_qid))
    mkpath(graphics_dir)

    for (i, sol) in enumerate(solutions)
        # println("Evaluating: ", sol.label, " (", sol.qid, ")")  # informational

        roles, reason = resolve_roles(sol, param_values, const_values, varying_input_qids, output_syms)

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
        # The model has at most one parameter (enforced in solve_ana.jl), so
        # this is either empty or a single "<name> : <symbol> = <value(s)>"
        # line. Used for the legend only in the single-value case -- see
        # the sweep handling in the 1D branch below for multiple values.
        parameter_legend = isempty(param_lines) ? "" : join(param_lines, ",  ")
        param_line_list = param_lines

        const_lines = [
            string(
                axis_title(string(const_syms[con.qid]), get(const_symbol_by_qid, con.qid, "")),
                " = ", const_values[con.qid] === nothing ? "<no value>" : const_values[con.qid]
            )
            for con in constants
        ]
        param_lines = vcat(param_lines, const_lines)

        formula_text = haskey(sol, :converted_formula) && sol.converted_formula !== nothing ?
            sol.converted_formula : ""

        if length(axis_ranges) == 1
            # If this solution's formula actually uses the (only) parameter,
            # and that parameter has more than one value, plot one curve per
            # value instead of a single curve -- each a different color
            # (Plots' default palette cycling), labeled with its value.
            param_role_idx = sweep_par === nothing ? nothing :
                findfirst(s -> s.represents_qid == sweep_par.qid, sol.symbols)
            sweep_values = param_role_idx === nothing ? Float64[] : sweep_par.values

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
                    these_roles[param_role_idx] = (:parameter, v)
                    these_values = map(grid) do coords
                        if !constraints_hold(resolved_constraints, coords; sweep_qid = sweep_par.qid, sweep_value = v)
                            NaN
                        else
                            args = [resolve_arg(role, coords) for role in these_roles]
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
                    println("Warning: ", sol.label, " (", sol.qid, "): no finite values on the grid ",
                            "(all points violate a constraint, or the formula is non-finite); plot skipped.")
                    continue
                end
                y_min, y_max = extrema(finite_all)
                ylo, yhi = padded_limits(y_min, y_max)
                plot!(plt, ylims = (ylo, yhi))
            else
                if isempty(finite_values)
                    println("Warning: ", sol.label, " (", sol.qid, "): no finite values on the grid ",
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
                    label = parameter_legend,
                    legend = isempty(parameter_legend) ? false : :topright,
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

            # Constants as small annotations stacked in the lower right corner
            # (the parameter, if any, is already in the legend above -- either
            # as parameter_legend or as the per-curve sweep labels).
            # (in the sweep case the other, single-valued parameters join them)
            ann_lines = length(sweep_values) > 1 ?
                vcat([l for (par, l) in zip(parameters, param_line_list) if par !== sweep_par], const_lines) :
                const_lines
            if !isempty(ann_lines)
                annotate_parameters!(
                    plt, ann_lines,
                    x_max - 0.03 * (x_max - x_min), y_min, 0.06 * (y_max - y_min)
                )
            end

            plt = with_title_rows(plt, sol.label, formula_text)

            plot_filename = joinpath(graphics_dir, string(safe_symbol(sol.label), "_", sol.qid, ".png"))
            savefig(plt, plot_filename)
            # println("  Saved curve plot to: ", plot_filename)  # informational

            # flush this solution's printed text before its
            # figure is displayed, so the two stay together and in order.
            try
                flush_captured_output()
            catch
            end

            display(plt)
            gui()
            curve_plots_shown += 1

        elseif length(axis_ranges) == 2
            # Square plotting area: aspect_ratio is (y-unit)/(x-unit) scale, so
            # using the ratio of the two ranges makes the axes box square
            # (identical to :equal when both ranges have the same length).
            x_span = maximum(axis_ranges[1]) - minimum(axis_ranges[1])
            y_span = maximum(axis_ranges[2]) - minimum(axis_ranges[2])
            square_ratio = (x_span > 0 && y_span > 0) ? x_span / y_span : :equal

            if isempty(finite_values)
                println("Warning: ", sol.label, " (", sol.qid, "): no finite values on the grid ",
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
            if !isempty(param_lines)
                annotate_parameters!(
                    plt, param_lines,
                    x_max - 0.03 * (x_max - x_min), y_min, 0.06 * (y_max - y_min)
                )
            end

            plt = with_title_rows(plt, sol.label, formula_text; figsize = (700, 780))

            plot_filename = joinpath(graphics_dir, string(safe_symbol(sol.label), "_", sol.qid, ".png"))
            savefig(plt, plot_filename)
            # println("  Saved heat map to: ", plot_filename)  # informational

            # flush this solution's printed text before its
            # figure is displayed, so the two stay together and in order.
            try
                flush_captured_output()
            catch
            end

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
# Turn a human-readable label into a clean identifier for display.
# (Symbolics.@parameters/@variables with $-interpolation don't actually
# require valid Julia syntax in the name since they bypass the parser --
# but a readable name makes the printed system, and filenames, useful.)
# ======================================================================

function safe_symbol(label::String)
    cleaned = replace(strip(label), r"[^A-Za-z0-9_]+" => "_")
    cleaned = replace(cleaned, r"_+" => "_")
    cleaned = strip(cleaned, '_')
    isempty(cleaned) && (cleaned = "x")
    occursin(r"^[0-9]", cleaned) && (cleaned = "_" * cleaned)
    return Symbol(cleaned)
end

# ======================================================================
# Add a second, smaller-font title row above a plot, as its own blank
# subplot (no axes/data), so it can never overlap the plot's own data --
# unlike an annotation placed at a data coordinate, or Plots' own
# multi-line `title`, which can't mix font sizes.
# ======================================================================

function blank_text_row(text_str::String, fontsize::Int)
    return plot(
        xlims = (0, 1), ylims = (0, 1),
        grid = false, showaxis = false, ticks = false, legend = false,
        annotations = (0.5, 0.5, Plots.text(text_str, fontsize, :center)),
        top_margin = 0Plots.mm, bottom_margin = 0Plots.mm
    )
end

# Thin footer row: date in the lower left corner, time in the lower right
# corner, both in small script.
function footer_row()
    stamp = Dates.now()
    return plot(
        xlims = (0, 1), ylims = (0, 1),
        grid = false, showaxis = false, ticks = false, legend = false,
        annotations = [
            (0.0, 0.5, Plots.text(Dates.format(stamp, "yyyy-mm-dd"), 5, :left)),
            (1.0, 0.5, Plots.text(Dates.format(stamp, "HH:MM:SS"), 5, :right))
        ],
        top_margin = 0Plots.mm, bottom_margin = 0Plots.mm
    )
end

function with_title_rows(plt, label_text::String, formula_text::String; figsize = nothing)
    extra = figsize === nothing ? NamedTuple() : (size = figsize,)

    isempty(formula_text) && return plot(
        blank_text_row(label_text, 9), plt, footer_row();
        layout = Plots.grid(3, 1, heights = [0.08, 0.89, 0.03]), extra...
    )

    return plot(
        blank_text_row(label_text, 9), blank_text_row(formula_text, 6), plt, footer_row();
        layout = Plots.grid(4, 1, heights = [0.08, 0.06, 0.83, 0.03]), extra...
    )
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
                sweep_value : resolve_arg(roles[k], coords)
            for k in eachindex(roles)
        ]
        Base.invokelatest(predicate, args...) === true || return false
    end
    return true
end


# ======================================================================
# Stack small annotation lines in a plot's lower right corner: x_pos is
# the right edge, y_base the bottom, dy the vertical spacing (all in data
# coordinates). The first line ends up topmost.
# ======================================================================

# y-limits with 5 % padding; a flat curve gets +-1 so the range is never empty.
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

function padded_limits(lo, hi)
    pad = hi > lo ? 0.05 * (hi - lo) : 1.0
    return (lo - pad, hi + pad)
end

function annotate_parameters!(plt, lines, x_pos, y_base, dy)
    n = length(lines)
    for (k, line) in enumerate(lines)
        annotate!(plt, x_pos, y_base + (n - k + 1) * dy, text(line, 6, :right))
    end
end

# ======================================================================
# Resolve one compiled-function argument's numeric value, given the role
# assigned to it (:parameter and :constant both carry the value itself,
# :input carries the axis index into `coords`, :output is an unused
# placeholder).
# ======================================================================

function resolve_arg(role, coords)
    kind, payload = role
    (kind == :parameter || kind == :constant) && return payload
    kind == :input && return coords[payload]
    return 0.0  # :output -- the LHS symbol itself, unused by the RHS
end

# ======================================================================
# Resolve every symbol of one solution to a role (:parameter or
# :constant with its value, :input with its axis index, :output as an
# unused placeholder), using each symbol's "symbol represents" QID.
#
# Returns (roles, nothing) on success, or (nothing, reason::String) if
# the solution can't be evaluated (missing compiled function, a symbol
# that doesn't resolve to anything known, or a parameter/constant with
# no value).
# ======================================================================

function resolve_roles(sol, param_values, const_values, varying_input_qids, output_syms)
    if !haskey(sol, :compiled_function) || sol.compiled_function === nothing
        return nothing, "no compiled function available"
    end

    roles = Vector{Tuple{Symbol,Any}}(undef, length(sol.symbols))
    unresolved = String[]

    for (i, s) in enumerate(sol.symbols)
        qid = s.represents_qid

        if qid !== nothing && haskey(param_values, qid)
            roles[i] = (:parameter, param_values[qid])
        elseif qid !== nothing && haskey(const_values, qid)
            roles[i] = (:constant, const_values[qid])
        elseif qid !== nothing && qid in varying_input_qids
            axis = findfirst(==(qid), varying_input_qids)
            roles[i] = (:input, axis)
        elseif qid !== nothing && haskey(output_syms, qid)
            roles[i] = (:output, nothing)
        else
            roles[i] = (:unknown, nothing)
            push!(unresolved, s.symbol)
        end
    end

    if !isempty(unresolved)
        return nothing, string(
            "could not resolve symbol(s) ", join(unresolved, ", "),
            " to a known parameter, input, or output"
        )
    end

    missing_values = [s.symbol for (s, r) in zip(sol.symbols, roles)
                       if (r[1] == :parameter || r[1] == :constant) && r[2] === nothing]
    if !isempty(missing_values)
        return nothing, string("parameter(s)/constant(s) ", join(missing_values, ", "), " have no numeric value")
    end

    return roles, nothing
end
