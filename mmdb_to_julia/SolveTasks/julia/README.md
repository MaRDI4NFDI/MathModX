# Making MathModDB executable

# Goal

Developing a general Julia/MTK code to make "Computational Tasks" in MathModDB executable (wherever this is possible with reasonable effort).

# Setup
Run inside julia the next two commands:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
cd(joinpath(repo_root, "mmdb_to_julia/SolveTasks/julia"))
```

# Analytical-solutions
Tasks for which analytical solutions are available: the solutions are evaluated and plotted, either as curve plots (for 1-dim cases) or as heatmap plots (for 2-dim cases)
Inside Julia type:    

```julia
include("solve_ana.jl")
```
and for e.g. the Kirsch solutions to the "plate with a hole" problem, run inside Julia

```julia
solve_ana("Q6775627") 
```
With a second argument `true`, `solve_ana("Q6775627", true)`, you are asked for every parameter (not for constants)
and for the minimum, maximum and number of values of every input with a range
whether to accept the default from the portal ([ENTER]) or to type another value; for curve plots you may type
several values for one parameter. `solve_ivp(qid, true)` works the same way (one value per parameter).
The `run_all_*.jl` scripts always use the defaults.
Alternatively, you can also ask for all the available solutions and run each one in turn

```julia
include("run_all_ana.jl") 
```

# Initial value problems
Tasks that correspond to (a set of coupled) ODEs with initial values are solved numerically
(ModelingToolkit + OrdinaryDiffEq) and plotted. Inside Julia type:

```julia
include("solve_ivp.jl")
```
and for e.g. the time evolution of the SIR model of epidemics run

```julia
solve_ivp("Q7395018")
```
Alternatively, you can ask for all the available initial value problems and run each one in turn

```julia
include("run_all_ivp.jl")
```

# How the code is organised
The two workflows (analytical solutions and IVPs), and later a third one for PDEs, are independent of each other.
Whatever they have in common lives in the `helpers_*.jl` files, so neither branch
includes code from the other one.

## The analytical-solutions branch
`solve_ana(qid)` reads a computational task from the portal (via `read_task_basics`) and
then collects its constraints (`get_formulas.jl`) and its analytical solutions
(`get_formulas.jl`, items with the role "analytical solution"). Every solution is a LaTeX formula
whose symbols are matched to the task's parameters, constants, inputs and output through the
"symbol represents" QIDs, never through the letters themselves. The formulas are compiled into
Julia functions (`latex_to_function.jl`), constraints into true/false functions, and
`eval_ana.jl` evaluates each solution over the grid of the input variables: one input gives a curve
plot, two inputs give a heat map. A parameter with several values yields one curve per value (curve plots only; heat maps need single-valued parameters).
`run_all_ana.jl` finds all such tasks with a SPARQL query and runs them in turn.

## The initial-value-problems branch
`solve_ivp(qid)` reads a computational task from the portal and then collects the initial conditions
(`get_formulas.jl`, role "initial condition") and the governing equations, i.e. the ODEs
(`get_formulas.jl`, role "governing equation"). Both are LaTeX formulas, e.g. `S(0) = S_0`
and `\frac{dS}{dt} = -\beta S I`. The symbol on the left-hand side of an ODE is its state
variable; the symbols of governing equations and initial conditions are again matched through
their "symbol represents" QIDs to time (the one input with a range), a state variable, a
parameter or a constant. The actual initial values (`S_0`) are parameters on the portal.
`eval_ivp.jl` builds the ModelingToolkit system, solves it with OrdinaryDiffEq and plots
all states over time, with the initial conditions in the legend and the ODEs as secondary title.
Several parameters are allowed, but each must have exactly one value. `run_all_ivp.jl` finds all IVP tasks with a SPARQL query
and runs them in turn.

## The PDE branch
For mathematical models based on partial differential equations (PDEs). Coming soon ...

## Helper files
| File | Purpose |
|---|---|
| `helpers_wikibase.jl` | Everything that talks to the portal's Wikibase API: HTTP GET with retry and back-off (`http_get_json`), API error checks, fetching entity claims and labels, extracting QIDs, quantities (with bounds) and strings from statements, and finding statements by their qualifier "object has role". Properties (PIDs) and roles (QIDs) are identified by their IDs, which are written directly into this file and the `get_*.jl` files, so renaming a label on the portal cannot break the lookups. |
| `helpers_task.jl` | The part of all workflows that is identical: the API address and `read_task_basics(qid)`, which identifies the task and reads and prints its parameters, constants, inputs and outputs (it stops with an error if a constant has more than one value, or if more than one parameter has several values; several values for one parameter are accepted only with `allow_sweep = true`, which `solve_ana` sets). |
| `helpers_plot.jl` | Plot utilities for both branches: GR backend and resolution, `safe_symbol` (labels to clean identifiers), `with_title_rows` (title, optional formula row, plot, and a footer with date lower left and time lower right), `annotate_parameters!` (constants in the lower right corner), and the counter `curve_plots_shown` that tells the `run_all_*.jl` scripts whether to pause for [ENTER]. |
| `helpers_sparql.jl` | `find_tasks_by_query`, which runs a SPARQL query at the MaRDI query service and returns the `(qid, label)` of every distinct task found, and `run_all_tasks`, the loop that runs a solver for each task (with the [ENTER] pauses). Used by both `run_all_*.jl` scripts. |

Other files: `get_parameters.jl` (parameters and constants), `get_inputs.jl` and `get_outputs.jl` read the
corresponding roles of a task (used by `read_task_basics`); `get_formulas.jl` reads the formula items
(analytical solutions, constraints, governing equations, initial conditions), all through the two generic
readers `get_role_formulas` / `get_role_values` in `helpers_wikibase.jl`; and `latex_to_julia.jl` /
`latex_to_function.jl` translate LaTeX formulas into Julia code and functions.

# Extra
If packages are missing then in Julia run:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
```

and then add missing package, e.g.
```julia
Pkg.add("MethodOfLines")
Pkg.add("OrdinaryDiffEq")   # needed for the initial value problems
Pkg.add("LaTeXStrings")     # typeset formulas in the plots
```
