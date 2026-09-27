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
and for e.g. Q6830767 run inside julia

```julia
execute("Q6830767") 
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

