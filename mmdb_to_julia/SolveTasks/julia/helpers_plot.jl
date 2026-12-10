# =======================================================
# Plotting helpers shared by the analytical-solution branch
# (eval_ana.jl) and the initial-value-problem branch
# (eval_ivp.jl)
# =======================================================
using Plots
using Dates
using LaTeXStrings
gr()
Plots.default(dpi = 300)  # export PNGs at a much higher resolution

# Number of curve plots (1D) displayed by the last call of
# evaluate_solution / evaluate_ivp. Curve plots do not pause for [ENTER] themselves; the
# run_all_*.jl script pauses after the task if this is > 0. (Heat maps
# still pause after each plot.)
curve_plots_shown = 0

# If true, the formula row under a plot title shows the formula typeset from
# its LaTeX source (GR's built-in TeX subset); if false, the converted
# plain-text formula is shown instead (set to false if a formula does not
# render properly).
use_latex_formulas = true

# Font size of the formula row (second title line) of the plots. Larger values
# are easier to read, but a long formula (e.g. several ODEs) may then not fit
# into the width of the plot.
formula_fontsize = 8

# LaTeX source of a formula, prepared for GR's TeX renderer: \dfrac/\tfrac
# become \frac, and \left / \right / \lvert / \rvert are dropped or turned
# into plain bars. Returns a LaTeXString.
function tex_formula(latex::AbstractString)
    s = String(latex)
    s = replace(s, r"\\[dt]frac" => "\\frac")
    s = replace(s, r"\\(?:left|right)(?![A-Za-z])\s*" => "")
    s = replace(s, r"\\[lr]vert(?![A-Za-z])" => "|")
    return latexstring(strip(s))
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

function blank_text_row(text_str::AbstractString, fontsize::Int)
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

# Thin header row, the counterpart of footer_row: "MathModX" in the upper left
# corner and the branch label (e.g. "analytical solutions") in the upper right
# corner, both in small script.
function header_row(branch::String)
    return plot(
        xlims = (0, 1), ylims = (0, 1),
        grid = false, showaxis = false, ticks = false, legend = false,
        annotations = [
            (0.0, 0.5, Plots.text("MathModX", 5, :left)),
            (1.0, 0.5, Plots.text(strip(branch_suffix(branch), [' ', '(', ')']), 5, :right))
        ],
        top_margin = 0Plots.mm, bottom_margin = 0Plots.mm
    )
end

# Save a figure as PNG and, next to it, as SVG and PDF (vector graphics) with the
# same name; returns the name of the PNG file. A format that cannot be written is
# reported and skipped.
function save_figure(fig, png_file::AbstractString)
    savefig(fig, png_file)
    base = splitext(png_file)[1]
    for ext in (".svg", ".pdf")
        try
            savefig(fig, base * ext)
        catch err
            printstyled("Could not write ", basename(base * ext), ": ", sprint(showerror, err), "\n"; color = :yellow)
        end
    end
    return png_file
end

# Title of a plot: the formula, followed by "where" and the definitions (LaTeX) of
# the quantities it uses (see used_definitions in helpers_definitions.jl), e.g.
#   h(t) = ... v_\infty ... \quad where \quad v_\infty \equiv \sqrt{...}
# `converted` is the plain-text version of the formula (used if use_latex_formulas
# is false), `symbols` its symbols, `defs` the definition table.
function titled_formula(formula, converted, symbols, defs)
    used = used_definitions(symbols, defs)
    if use_latex_formulas
        tex = string(formula)
        texts = [string(d.formula) for d in used if d.formula !== nothing]
        isempty(texts) || (tex = string(tex, "\\quad\\mathrm{where}\\quad ", join(texts, ",\\quad ")))
        return tex_formula(tex)
    end
    text = converted === nothing ? string(formula) : string(converted)
    texts = [string(d.converted_formula) for d in used if haskey(d, :converted_formula) && d.converted_formula !== nothing]
    isempty(texts) || (text = string(text, "   where   ", join(texts, ",   ")))
    return text
end

# Figure size of all plots: A5 in portrait mode (148 x 210 mm), as pixels at
# 96 dpi. The PNG is written with dpi = 300 (see above), i.e. about 1750 x 2480
# pixels, which prints on A5 at its true size (a 8 pt font stays 8 pt on paper).
a5_portrait_size() = (559, 794)

# panels: a single plot, or a vector of plots that are stacked vertically (they
# share the abscissa; the last one carries the x axis label)
function with_title_rows(panels, label_text::String, formula_text::AbstractString; figsize = nothing, branch::String = "", panel_aspect = nothing)
    extra = figsize === nothing ? NamedTuple() : (size = figsize,)
    panel_list = panels isa AbstractVector ? collect(Any, panels) : Any[panels]
    n = length(panel_list)

    # heights of the thin rows in pixels, converted to fractions of the figure height
    # (so that they look the same on a tall A5 page and on a small figure)
    total_h = figsize === nothing ? 680.0 : float(figsize[2])
    head_h, label_h, formula_h, foot_h = 20 / total_h, 48 / total_h, 48 / total_h, 20 / total_h
    has_formula = !isempty(formula_text)
    main_height = 1 - head_h - label_h - foot_h - (has_formula ? formula_h : 0.0)

    # the last panel is a bit taller: it also holds the tick labels and the x label
    weights = ones(n)
    n > 1 && (weights[end] = 1.3)
    panel_heights = main_height .* weights ./ sum(weights)

    # Heat maps keep square data cells (aspect_ratio). In a tall page the plot
    # area would then be much taller than needed and Plots would pad the y axis
    # with white space. So the single panel gets only the height it can use
    # (panel_aspect = y range / x range; about 212 px of the width go to margins,
    # axis labels and colorbar, about 195 px of the height to title margin and x axis)
    # and the rest is split into empty rows above and below it.
    pad_h = 0.0
    if panel_aspect !== nothing && n == 1 && figsize !== nothing
        want_h = ((figsize[1] - 212) * panel_aspect + 195) / total_h
        if want_h < panel_heights[1]
            pad_h = (panel_heights[1] - want_h) / 2
            panel_heights = [want_h]
        end
    end

    rows = Any[header_row(branch), blank_text_row(label_text, 8)]
    has_formula && push!(rows, blank_text_row(formula_text, formula_fontsize))
    pad_h > 0 && push!(rows, blank_text_row("", 8))
    append!(rows, panel_list)
    pad_h > 0 && push!(rows, blank_text_row("", 8))
    push!(rows, footer_row())

    heights = vcat(has_formula ? [head_h, label_h, formula_h] : [head_h, label_h],
                   pad_h > 0 ? [pad_h] : Float64[], panel_heights, pad_h > 0 ? [pad_h] : Float64[], [foot_h])
    return plot(rows...; layout = Plots.grid(length(rows), 1, heights = heights), extra...)
end

# ======================================================================
# Stack small annotation lines in a plot's lower right corner: x_pos is
# the right edge, y_base the bottom, dy the vertical spacing (all in data
# coordinates). The first line ends up topmost.
# ======================================================================

function annotate_parameters!(plt, lines, x_pos, y_base, dy)
    n = length(lines)
    for (k, line) in enumerate(lines)
        annotate!(plt, x_pos, y_base + (n - k + 1) * dy, text(line, 6, :right))
    end
end

# ======================================================================
# y range of a curve plot: the data range with 5 % padding (a flat curve gets
# +-1 so that the range is never empty) ...
# ======================================================================
function padded_limits(lo, hi)
    pad = hi > lo ? 0.05 * (hi - lo) : 1.0
    return (lo - pad, hi + pad)
end

# ... unless the output quantity has a minimum and/or maximum value on the portal:
# these replace the corresponding limit (`out` is the output tuple with the fields
# min and max, or nothing). An unusable range (minimum >= maximum) is ignored.
function output_ylims(auto_limits, out)
    out === nothing && return auto_limits
    lo_given, hi_given = get(out, :min, nothing), get(out, :max, nothing)
    lo = lo_given === nothing ? auto_limits[1] : Float64(lo_given)
    hi = hi_given === nothing ? auto_limits[2] : Float64(hi_given)
    return lo < hi ? (lo, hi) : auto_limits
end
