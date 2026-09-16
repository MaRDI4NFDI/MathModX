using ModelingToolkit

# Free fall in vacuum
@parameters t g
@variables x(t) v(t)

D = Differential(t)

eqs = [
         D(x) ~ v,
         D(v) ~ g
      ]

@named sys = ODESystem(eqs, t)

equations(sys)
unknowns(sys)
parameters(sys)


# Free fall with drag
# Data from https://portal.mardi4nfdi.de/wiki/Free_fall_model_(air_drag)
@parameters A CD rho g m t v x
@variables x(t) v(t)
D = Differential(t)
eqs = [
      D(x) ~ v,
      D(v) ~ -g + (rho*CD*A*v^2)/(2*m
      ]
      
@mtkcompile sys = ODESystem(eqs, t)

equations(sys)
unknowns(sys)
parameters(sys)

# Solve a problem
params = [
            A => 42,
            CD => 42,
            rho => 42,
            g => 9.81,
            m => 42
         ]
u0 = [
         x => 100.0
         v => 0.0
      ]
tspan = (0.0, 10.0)
prob = ODEProblem(sys, merge(Dict(u0), Dict(params)), tspan)

# Now this can be solved, but apparently this system is fragmented, so we need:
using OrdinaryDiffEqTsit5
sol = solve(prob, Tsit5())

