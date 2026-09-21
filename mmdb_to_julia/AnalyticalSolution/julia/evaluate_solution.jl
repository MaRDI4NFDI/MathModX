# ===============================
# Evaluate an analytical solution 
# in ONE or in TWO dimensions
# ===============================

function evaluate_solution(
    parameters::Vector{NamedTuple{(:label, :qid, :value), NTuple{3, Any}}},
	inputs::Vector{NamedTuple{(:label, :qid, :min, :max, :n_values), NTuple{5, Any}}},
	outputs::Vector{NamedTuple{(:label, :qid), NTuple{2, Any}}}
)

	if length(inputs)==1
		println("HALLO 1D")
	elseif length(inputs)==2
		println("HALLO 2D")
	else
		println("Evaluation only possible for functions in 1d or in 2d")
		return
	end
	
println(parameters)
println(inputs)
println(outputs)

end
