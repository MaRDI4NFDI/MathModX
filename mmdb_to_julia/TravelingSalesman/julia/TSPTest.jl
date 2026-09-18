import Pkg;
Pkg.add("JuMP")
Pkg.add("GLPK")
using JuMP, GLPK


import Plots
import Random
import Test

include("selected_edges.jl")
include("subtour.jl")
include("build_tsp_model.jl")
include("generate_distance_matrix.jl")
include("generate_distances_example.jl")
include("plot_tour.jl")


#=n = 100
X, Y, d = generate_distance_matrix(n);
d=#

X, Y, d = generate_distances_example();
d
n=length(X)

subtour(x::Matrix{Float64}) = subtour(selected_edges(x, size(x, 1)), size(x, 1))
subtour(x::AbstractMatrix{VariableRef}) = subtour(value.(x))

optimizer=GLPK.Optimizer
iterative_model = build_tsp_model(d, n, optimizer)

optimize!(iterative_model)
assert_is_solved_and_feasible(iterative_model)
time_iterated = solve_time(iterative_model)
cycle = subtour(iterative_model[:x])
while 1 < length(cycle) < n
    println("Found cycle of length $(length(cycle))")
    S = [(i, j) for (i, j) in Iterators.product(cycle, cycle) if i < j]
    @constraint(
        iterative_model,
        sum(iterative_model[:x][i, j] for (i, j) in S) <= length(cycle) - 1,
    )
    optimize!(iterative_model)
    assert_is_solved_and_feasible(iterative_model)
    global time_iterated += solve_time(iterative_model)
    global cycle = subtour(iterative_model[:x])
end

objective_value(iterative_model)

time_iterated


plot_tour(X, Y, value.(iterative_model[:x]))