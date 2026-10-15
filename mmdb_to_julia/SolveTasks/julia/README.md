# Making MathModDB executable

### Developing a general Julia/MTK code to deal with analytical solutions in MathModDB where available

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
include("solve_exact.jl")
```
and for e.g. the Kirsch solutions to the "plate with a hole" problem, run inside Julia

```julia
solve_exact("Q6775627") 
```
Alternatively, you can also ask for all the available solutions and run each one in turn

```julia
include("run_all_exact.jl") 
```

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
```

