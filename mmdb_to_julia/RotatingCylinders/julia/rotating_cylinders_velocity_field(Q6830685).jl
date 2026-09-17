using ModelingToolkit
using Symbolics
using Plots

# define symbolic variables and parameters
@variables R
@parameters A B 

# define the symbolic expression for the velocity field
v = A*R + B/R

# generate a numerical function from the symbolic expression
v_fun = Symbolics.build_function(v, R, A, B; expression = Val(false))

# parameter values
A_val = 1.0
B_val = 1.0

# create a range of R values
Rs = range(1.0, 2.0, length=200)

# evaluate the function at the given R values
v_vals = [v_fun(r, A_val, B_val) for r in Rs]

# plot the result
plot(
    Rs,
    v_vals,
    xlabel = "R",
    ylabel = "v(R)",
    label = "v(R)",
    linewidth = 2
)