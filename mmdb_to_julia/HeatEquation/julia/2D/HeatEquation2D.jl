using ModelingToolkit, MethodOfLines, DomainSets, Plots
using OrdinaryDiffEqBDF
using ModelingToolkit: t_nounits as t

# -----------------------------
# 1. Parameters and variables
# -----------------------------
@parameters x y
@parameters α = 1.0          # thermal diffusivity
@variables u(..)

Dxx = Differential(x)^2
Dyy = Differential(y)^2
Dt  = Differential(t)

# -----------------------------
# 2. PDE: ∂u/∂t = α (∂²u/∂x² + ∂²u/∂y²)
# ~ stands for left-hand side equals right-hand side" symbolically
# -----------------------------
eq = Dt(u(t, x, y)) ~ α * (Dxx(u(t, x, y)) + Dyy(u(t, x, y)))

# -----------------------------
# 3. Domain
# -----------------------------
x_min, x_max = 0.0, 1.0
y_min, y_max = 0.0, 1.0
t_min, t_max = 0.0, 0.1

domains = [t ∈ Interval(t_min, t_max),
           x ∈ Interval(x_min, x_max),
           y ∈ Interval(y_min, y_max)]

# -----------------------------
# 4. Boundary & initial conditions
#    (Dirichlet BCs = 0 on all 4 edges, 2D sinusoidal IC)
# -----------------------------
bcs = [u(t_min, x, y) ~ sin(π * x) * sin(π * y),   # initial condition
       u(t, x_min, y) ~ 0.0,                       # left edge
       u(t, x_max, y) ~ 0.1,                       # right edge
       u(t, x, y_min) ~ 0.0,                       # bottom edge
       u(t, x, y_max) ~ 0.1]                       # top edge

# -----------------------------
# 5. Build the PDE system
# -----------------------------
@named pdesys = PDESystem(eq, bcs, domains, [t, x, y], [u(t, x, y)], [α])

# -----------------------------
# 6. Discretize in space (method of lines)
# -----------------------------
dx = 0.05
dy = 0.05
discretization = MOLFiniteDifference([x => dx, y => dy], t)

prob = discretize(pdesys, discretization)

# -----------------------------
# 7. Solve the resulting ODE system in time
# Using a 5th-order explicit Runge-Kutta method
# 0.01 is the time step for output sampling, not the internal solver step size
# -----------------------------
# sol = solve(prob, Tsit5(), saveat = 0.01)

sol = solve(prob, DFBDF(), saveat = 0.01)

# -----------------------------
# 8. Extract solution grids
# -----------------------------
discrete_x = sol[x]
discrete_y = sol[y]
discrete_t = sol[t]
solu = sol[u(t, x, y)]   # solu[i, j, k] = u at time i, position (x_j, y_k)

println("Solved u(t,x,y) on grid of size ", size(solu))

# -----------------------------
# 9. Plot: heatmap snapshots at a few times
# -----------------------------
n_snapshots = 6
snapshot_idxs = round.(Int, range(1, length(discrete_t), length = n_snapshots))

plots_list = [
    heatmap(discrete_x, discrete_y, solu[i, :, :]',
            xlabel = "x", ylabel = "y",
            title = "t = $(round(discrete_t[i], digits=2))",
            color = :thermal, clims = (0, 1), colorbar = false)
    for i in snapshot_idxs
]

combined = plot(plots_list..., layout = (2, 3), size = (1000, 600))
savefig(combined, "heat_equation_2d_snapshots.png")
display(combined)

# -----------------------------
# 10. Optional: animation over time
# -----------------------------
anim = @animate for i in 1:length(discrete_t)
    heatmap(discrete_x, discrete_y, solu[i, :, :]',
            xlabel = "x", ylabel = "y",
            title = "u(x,y) at t = $(round(discrete_t[i], digits=2))",
            color = :thermal, clims = (0, 1))
end
gif(anim, "heat_equation_2d.gif", fps = 2)
