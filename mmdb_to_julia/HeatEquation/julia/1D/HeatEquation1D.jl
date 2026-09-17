using ModelingToolkit, MethodOfLines, DomainSets, DifferentialEquations, Plots
using ModelingToolkit: t_nounits as t, D_nounits as D
using OrdinaryDiffEqBDF

# -----------------------------
# 1. Parameters and variables
# -----------------------------
@parameters x
@parameters α = 1.0          # thermal diffusivity
@variables u(..)

Dx  = Differential(x)
Dxx = Differential(x)^2
Dt  = Differential(t)

# -------------------------------------------------------------------------
# 2. PDE: ∂u/∂t = α ∂²u/∂x²
# ~ stands for left-hand side equals right-hand side" symbolically
# --------------------------------------------------------------------------
eq = Dt(u(t, x)) ~ α * Dxx(u(t, x))

# --------------------------------------------------------------------------
# 3. Domain
# --------------------------------------------------------------------------
x_min, x_max = 0.0, 1.0
t_min, t_max = 0.0, 1.0

domains = [t ∈ Interval(t_min, t_max),
           x ∈ Interval(x_min, x_max)]

# --------------------------------------------------------------------------
# 4. Boundary & initial conditions
#    (Dirichlet BCs, sinusoidal IC)
# --------------------------------------------------------------------------
bcs = [u(t_min, x) ~ sin(π * x),          # initial condition
       u(t, x_min) ~ 0.0,                 # left boundary
       u(t, x_max) ~ 0.0]                 # right boundary

# ---------------------------------------------------------------------------
# 5. Build the PDE system
# ---------------------------------------------------------------------------
@named pdesys = PDESystem(eq, bcs, domains, [t, x], [u(t, x)], [α])

# ----------------------------------------------------------------------------
# 6. Discretize in space (method of lines)
# ----------------------------------------------------------------------------
dx = 0.05
discretization = MOLFiniteDifference([x => dx], t)

prob = discretize(pdesys, discretization)

# -----------------------------------------------------------------------------
# 7. Solve the resulting DAE system in time
# Using DFBDF, a fully-implicit variable-order (1st-5th) BDF method for DAEs
# (required because MOL discretization with Dirichlet BCs produces a DAE
#  with this MethodOfLines version, not a plain ODE)
# 0.05 is the time step for output sampling, not the internal solver step size
# -----------------------------------------------------------------------------
sol = solve(prob, DFBDF(), saveat = 0.05)

# -----------------------------------------------------------------------------
# 8. Extract solution grids
# -----------------------------------------------------------------------------
discrete_x = sol[x]
discrete_t = sol[t]
solu = sol[u(t, x)]   # solu[i, j] = u at time i, position j

println("Solved u(t,x) on grid of size ", size(solu))

# -----------------------------------------------------------------------------
# 9. Plot: heatmap of u(t,x)
# -----------------------------------------------------------------------------
hm = heatmap(discrete_x, discrete_t, solu,
             xlabel = "x", ylabel = "t", title = "u(t,x) — 1D Heat Equation",
             color = :thermal, colorbar_title = "u")
savefig(hm, "heat_equation_heatmap.png")
display(hm)

# Optional: a few snapshot line plots at different times
snapshot_plot = plot(xlabel = "x", ylabel = "u(t,x)", title = "Snapshots over time")
for (i, ti) in enumerate(discrete_t)
    if i % max(1, length(discrete_t) ÷ 6) == 0   # ~6 curves total
        plot!(snapshot_plot, discrete_x, solu[i, :], label = "t = $(round(ti, digits=2))")
    end
end
savefig(snapshot_plot, "heat_equation_snapshots.png")
display(snapshot_plot)