# ===============================
# Evaluate an analytical solution
# in ONE or in TWO dimensions
# ===============================

function evaluate_solution(
    parameters::Vector{<:NamedTuple{(:label, :qid, :value)}},
    inputs::Vector{<:NamedTuple{(:label, :qid, :min, :max, :n_values)}},
    outputs::Vector{<:NamedTuple{(:label, :qid)}}
)

	if length(inputs)>2
		println("Evaluation only possible for functions in 1d or in 2d")
		return
	end
	
# println(parameters)
# println(inputs)
# println(outputs)

#	if length(inputs)==1
#		println("HALLO 1D")
#	elseif length(inputs)==2
#		println("HALLO 2D")
#	end
end
