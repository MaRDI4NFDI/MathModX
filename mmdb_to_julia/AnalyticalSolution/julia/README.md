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
Let it run by typing inside julia:    

```julia
include("Execute.jl")
```

# Extra
If packages are missing then in julia run:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
```

and then add missing package, e.g.
```julia
Pkg.add("MethodOfLines")
```

Next things to be done in Sep 2026

* get_formula.jl: Get LaTex formula from "defining formulation" for given API and QID

* get_symbols.jl: Get LaTex symbols from "in defining formulation" for given API and QID for use in symbolic Julia/MTK
