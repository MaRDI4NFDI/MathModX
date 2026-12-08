# Making MathModDB executable

**MathModX** stands for **M**aking **M**ath**M**od e**X**ecutable: the code in this folder makes the
"Computational Tasks" of MathModDB executable.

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
several values for one parameter. `solve_ivp(qid, true)` works the same way.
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
plot, two inputs give a heat map. A parameter with several values yields one curve per value (curve plots only; heat maps need single-valued parameters). If several solutions (output quantities) use that parameter, there is one plot per parameter value with the curves of all these output quantities together; if only one solution uses it, its curves for the different values share one plot.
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
Several parameters are allowed, but at most one of them may have several values; that one is swept and gives one solution and one plot per value, each with all state variables together. `run_all_ivp.jl` finds all IVP tasks with a SPARQL query
and runs them in turn.

## The PDE branch
For mathematical models based on partial differential equations (PDEs). Coming soon ...

## Where the values come from: inputs, parameters and constants
All three kinds of quantities are items attached to the computational task with the qualifier
"object has role" (input Q6480299, parameter Q6480341, constant Q6480317). Their numbers are
read from further qualifiers of that statement and printed at the start of every run. Symbols in
formulas are always matched to them through their QIDs.

**Inputs** (`get_inputs.jl`) are the independent variables. Each has a range given by
"minimum value" (P1614), "maximum value" (P1615) and "number of values" (P2640; if missing, 63 are used).
An input has a range only if both minimum and maximum exist. Inputs with a range are the *varying* inputs:
in the analytical branch one varying input gives a curve plot, two give a heat map; in the IVP branch the
one input with a range is time (`tspan` and the output times). Inputs without a range are not varied.

**Parameters** (`get_parameters.jl`) get their values from "numeric value" (P1566). Several values are always sorted in ascending order (also when typed in the interactive mode). A parameter may carry
several values, which is used for curve plots in the analytical branch (one varying input) and in the IVP branch:
at most one parameter may have several values, and it gives one plot per value (or, in the analytical branch with only
one solution using it, one curve per value). Heat maps need exactly one value per parameter, otherwise the run
stops with an error. In the IVP branch a parameter is either part of
a governing equation (it becomes a ModelingToolkit parameter) or part of an initial condition (it gives the
initial value); parameters used in neither are ignored with a note.

**Constants** (`get_constants` in `get_parameters.jl`) are fixed numbers with exactly one value (more than one is an error). The
value is read like a parameter's, from "numeric value" (P1566) of the role statement. If the task gives
*no* value, the constant's own item (its QID) is searched for a "numeric value" statement; such a value
is marked in the printout with `[value taken from the constant's own item]`. If neither has a value, the
run stops with an error in both branches.
In the IVP branch constants are inserted as plain numbers into the equations and initial conditions.

**Interactive mode.** `solve_ana(qid, true)` and `solve_ivp(qid, true)` (second argument `true`) let you override
the values before anything is computed; `false` (the default, and what `run_all_*.jl` use) takes the portal's values.
For every parameter you are asked whether to accept the default ([ENTER]) or to type another value;
for the analytical branch several values (separated by blanks, commas or semicolons) are accepted for one
parameter. For every input with a range you are asked for minimum, maximum and number of values (the minimum must be
smaller than the maximum, the number an integer of at least 2). Parameters without a value and inputs without a range can be
given one this way ([ENTER] leaves them as they are). Constants are never asked for. The final values are printed as
"Model parameters used" and "Input variables used".

**Plots** list the parameters and constants in the lower right corner (in the IVP branch only those not already
shown through an initial condition in the legend); a swept parameter appears in the curve legend instead.

## Settings file (JSON)
At the end of every run, `solve_ana` and `solve_ivp` write all settings and values to a JSON file next to the
graphics: `graphics/<task label>_<task QID>/<task label>_<task QID>_<branch>.json`, with `<branch>` = `ana` or
`ivp` (the branch is also stored inside the file as `"branch"`; further branches will get their own tag).
The file contains the task (QID, label), date and time, Julia version, API address, whether the interactive mode
was used, the final inputs (minimum, maximum, number of values), parameters (all values) and constants, each with its
origin (`portal`, or `user` for values typed in the interactive mode; `task` or `constant item` for constants),
the outputs and the formulas of the branch with their symbols and the QIDs they represent (analytical branch:
constraints and analytical solutions; IVP branch: initial conditions and governing equations).
It is written by `write_task_json` in `helpers_json.jl`; at the end of a run the console shows the output folder, followed by the names of the graphics files and of the settings file. A later run of the same task and branch overwrites it,
like the graphics.

### Reproducing a calculation from the settings file
```julia
include("rerun.jl")
rerun("ana", "Q6775627")    # branch code ("ana" or "ivp") and QID of the computational task
rerun("graphics/<task label>_<task QID>/<task label>_<task QID>_ana.json")   # alternatively: the file itself
```
With branch code and QID, `rerun` looks for the settings file under `graphics/`.
`rerun` reads the file and runs the branch recorded in it with exactly the stored inputs, parameters, constants
and formulas. **It does not read anything from the portal**, so it also works when the portal is down.
This is possible because `solve_ana` and `solve_ivp` are split into a part that collects the data from the
portal and a part that works on the collected data (`run_ana` / `run_ivp`); `rerun` feeds the second part with the
data from the file. Printout, plots and the graphics folder are the same as in the original run; the settings file
itself is not overwritten. To change values and keep them, edit them in the interactive mode of a normal run
(`solve_ana(qid, true)`), which writes a new settings file.

## Helper files
| File | Purpose |
|---|---|
| `helpers_wikibase.jl` | Everything that talks to the portal's Wikibase API: HTTP GET with retry and back-off (`http_get_json`), API error checks, fetching entity claims and labels, extracting QIDs, quantities (with bounds) and strings from statements, and finding statements by their qualifier "object has role". Properties (PIDs) and roles (QIDs) are identified by their IDs, which are written directly into this file and the `get_*.jl` files, so renaming a label on the portal cannot break the lookups. |
| `helpers_task.jl` | The part of all workflows that is identical: the API address and `read_task_basics(qid)`, which identifies the task and reads and prints its parameters, constants, inputs and outputs (see the section above for where the values come from; it stops with an error if a constant has more than one value, or if more than one parameter has several values; several values for one parameter are accepted only with `allow_sweep = true`, which `solve_ana` and `solve_ivp` set). |
| `helpers_plot.jl` | Plot utilities for both branches: GR backend and resolution, `safe_symbol` (labels to clean identifiers), `with_title_rows` (title, optional formula row, plot, and a footer with date lower left and time lower right), `annotate_parameters!` (parameters and constants in the lower right corner), and the counter `curve_plots_shown` that tells the `run_all_*.jl` scripts whether to pause for [ENTER]. |
| `rerun.jl` | `rerun(file)`: reads a settings file and re-runs the stored calculation without any access to the portal. |
| `helpers_json.jl` | `write_task_json`, which writes all settings and values of a run to the JSON file described above. |
| `helpers_sparql.jl` | `find_tasks_by_query`, which runs a SPARQL query at the MaRDI query service and returns the `(qid, label)` of every distinct task found, and `run_all_tasks`, the loop that runs a solver for each task (with the [ENTER] pauses). Used by both `run_all_*.jl` scripts. |

Other files: `find_ids.jl` (one-off helper that lists the PIDs/QIDs of the properties and roles by label, to check the fixed IDs used in the code), `get_parameters.jl` (parameters and constants), `get_inputs.jl` and `get_outputs.jl` read the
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
