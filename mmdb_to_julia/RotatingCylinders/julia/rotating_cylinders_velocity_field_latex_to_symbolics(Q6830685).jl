using PythonCall
using ModelingToolkit
using Symbolics
using Plots
# ---------------------------------------------------------------------------- #
# Convert a LaTeX formula into a Julia symbolic function and plot it numerically
# ---------------------------------------------------------------------------- #

# import the necessary Python modules
sympy = pyimport("sympy")
latex_parser = pyimport("sympy.parsing.latex")

# define LaTeX formula for the velocity field
latex = raw"A R + \frac{B}{R}"
# parse the LaTeX formula into a SymPy expression
sym_expr = latex_parser.parse_latex(latex)

# convert SymPy expression to a clean string
expr_str = pyconvert(String, sympy.sstr(sym_expr))

println("Parsed expression: ", expr_str)

# define symbolic variables and parameters
@variables R
@parameters A B

# convert string expression to a Julia symbolic expression
v = Meta.parse(expr_str)

# generate a numerical function from the symbolic expression
v_fun = Symbolics.build_function(v, R, A, B; expression = Val(false))

# create a range of R values
Rs = range(1.0, 2.0, length=200)

# evaluate the function at the given R values
v_vals = [v_fun(r, 1.0, 1.0) for r in Rs]

# plot the result
plot(Rs, v_vals, xlabel="R", ylabel="v(R)", label="v(R)")