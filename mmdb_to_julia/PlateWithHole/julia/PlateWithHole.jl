using ModelingToolkit
using Plots
gr() # Force GKS Qt backend

# =======================================================
# Prepare to extract input variables and parameters
# from a computational task available at the MaRDI portal
# =======================================================
include("get_input.jl")
include("get_parameter.jl")
include("get_formula.jl")
include("latex_to_julia.jl")

# ===========================================
# Define symbolic variables and parameters
# ===========================================
# Independent spatial variables (Cartesian coordinates)
@parameters x y

# Physical parameters: mechanical load (p), hole radius (a)
@parameters a p

# Stress component (output)
@variables σ

# =============================================
# Using the API of MathModDB
# =============================================
const API = "https://portal.mardi4nfdi.de/w/api.php"
const QID = "Q6775627"

# =============================================
# Get model parameters
# =============================================
radius_of_hole, hole_label = get_parameter(API, "Q6775583", QID)
mechanical_load, load_label = get_parameter(API, "Q6775600", QID)

# ==========================================
# Get input parameters and generate grids
# ==========================================
x_min, x_max, num_x, x_label = get_input(API, "Q6775608", QID)
y_min, y_max, num_y, y_label = get_input(API, "Q6775609", QID)
x_arr = range(x_min, x_max, num_x)
y_arr = range(y_min, y_max, num_y)
theta_vals = range(0, 2π, length=100)

# ==========================================
# Evaluate and plot each output quantity
# ==========================================
string1 = load_label*": "*string(mechanical_load)
string2 = hole_label*": "*string(radius_of_hole)

# QIDs of the three stress-component formulas to fetch and plot
output_qids = ["Q7284474", "Q7284475", "Q7284476"]
for qid in output_qids
    func, label = get_formula(API, qid)

    # Matrix to store the calculated stress at each (x, y) coordinate
    stress = zeros(length(y_arr), length(x_arr))

    for (j, y) in enumerate(y_arr)
        for (i, x) in enumerate(x_arr)
            current_r = sqrt(x^2 + y^2)
            if current_r < radius_of_hole
                # Inside the hole, there is no material (stress is zero)
                stress[j, i] = NaN
            else
                stress[j, i] = func([x, y, mechanical_load, radius_of_hole])
            end
        end
    end

    my_plot = heatmap(x_arr, y_arr, stress,
        color = :jet,
        # clim = (-mechanical_load, 3 * mechanical_load), 
        aspect_ratio = :equal,
        xlabel = x_label,
        ylabel = y_label,
        title = label,
        xlims = (x_min, x_max),
        ylims = (y_min, y_max)
    )
    plot!(my_plot, radius_of_hole .* cos.(theta_vals), radius_of_hole .* sin.(theta_vals),
          color=:black, lw=2, label="hole boundary")

    # Small-font annotations in the lower right corner of the plot
    margin_x = 0.03 * (x_max - x_min)
    margin_y = 0.05 * (y_max - y_min)
    annotate!(my_plot, x_max - margin_x, y_min + 2 * margin_y, text(string1, 6, :right))
    annotate!(my_plot, x_max - margin_x, y_min + margin_y, text(string2, 6, :right))

    graphics_filename = label * ".png"
    savefig(my_plot, graphics_filename)
    println("Saved plot to: ", graphics_filename)

    display(my_plot)
    gui()
    println("Press [ENTER] to continue")
    readline()
end
