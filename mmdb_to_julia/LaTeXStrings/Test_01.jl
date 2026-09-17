using ModelingToolkit
using Plots
using LaTeXStrings

# 1. Define the symbolic variables and parameters via MTK
@variables t x(t)
@parameters k

# A full LaTeX equation string with LHS and RHS
latex_equation_raw = "x = k * t^2"

# Split the string into Left-Hand Side and Right-Hand Side
lhs_str, rhs_str = split(latex_equation_raw, "=")

# Parse both strings into Julia expressions
lhs_expr = Meta.parse(strip(lhs_str))
rhs_expr = Meta.parse(strip(rhs_str))

# Create a valid MTK symbolic equation using the ~ operator
# We map the expressions directly into the MTK symbolic environment
mtk_eq = eval(lhs_expr) ~ eval(rhs_expr)

println("Constructed MTK Equation: ", mtk_eq)

# 2. Compile the RHS expression into an executable function for evaluation
# build_function optimizes the symbolic math into high-performance machine code
f_expr = build_function(eval(rhs_expr), t, k)
f_compiled = eval(f_expr) 

# 3. Evaluate the compiled function over a grid
t_vals = 0.0:0.1:10.0
k_val = 1.8
x_vals = [f_compiled(t, k_val) for t in t_vals]

# 4. Generate the Plot with safeguards to keep the window open
p = plot(t_vals, x_vals, 
    label=L"x(t) = k \cdot t^2", 
    title="Evaluating LHS = RHS LaTeX Equations via MTK",
    xlabel="Time (t)", 
    ylabel="Response (x)",
    lw=2
)

# Explicitly command the graphical engine to spawn the window
display(p)
gui()

# Pause execution so the terminal process doesn't close the window instantly
println("Press Enter to close the plot window...")
readline()