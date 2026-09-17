using Symbolics
using ModelingToolkit

# ------------------------------------------------------------------
# Convert from LaTeX to a compilable Julia function
# ------------------------------------------------------------------
function latex_to_function(latex_equation::String, latex_symbols::Vector{String})

	julia_equation = latex_to_julia(latex_equation)
	lhs_str, rhs_str = split(julia_equation, "=")
	lhs_expr = Meta.parse(strip(lhs_str))
	rhs_expr = Meta.parse(strip(rhs_str))
	equation = eval(lhs_expr) ~ eval(rhs_expr)
	println("Constructed MTK Equation: ", equation)
	julia_function = build_function(equation.rhs, latex_symbols; expression = Val{false})
	println("Label of this equation: ", label, "\n")

return(julia_function, label)
end