# Making MathModDB executable

### Developing a general Julia/MTK code to deal with analytical solutions and initial value problems (IVPs) in MathModDB where available

# Setup
Run inside julia the next two commands:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
cd(joinpath(repo_root, "mmdb_to_julia/AnalyticalSolution/julia"))
```

# Execute
Let it run by typing inside Julia:    

```julia
include("solve_ana.jl")
```
and for e.g. the Kirsch solutions to the "plate with a hole" problem, run inside Julia

```julia
solve_exact("Q6775627") 
```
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
The initial value of each ODE is the portal item labelled "Initial <label of the output variable>".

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
```

