using ModelingToolkit
using ModelingToolkit: t_nounits as t, D_nounits as D
@parameters β γ
@variables S(t) I(t) R(t)
using OrdinaryDiffEq

@parameters β γ
@variables S(t) I(t) R(t)


eqs = [
    D(S) ~ -β * S * I,
    D(I) ~  β * S * I - γ * I,
    D(R) ~  γ * I
]

@named sir = ODESystem(eqs, t)

# Parameters
p = [
    β => 0.3,
    γ => 0.1
]

# Initial conditions
u0 = [
    S => 0.99,
    I => 0.01,
    R => 0.0
]

tspan = (0.0, 160.0)

# Build and solve problem
prob = ODEProblem(structural_simplify(sir), merge(Dict(u0), Dict(p)), tspan)
sol = solve(prob, Tsit5())

# Access solution
println(sol[S])
println(sol[I])
println(sol[R])

using Plots

plot(sol,
    idxs=[S, I, R],
    xlabel="Time",
    ylabel="Population Fraction",
    label=["S" "I" "R"])