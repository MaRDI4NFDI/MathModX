A simple, yet instructive, use case how MTK can be used to solve a single ODE.

https://portal.mardi4nfdi.de/wiki/Item:Q6675406

# Setup
Run inside julia the next two commands:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__)) 
cd(joinpath(repo_root, "mmdb_to_julia/FreeFall/julia"))
```

# Execute
Let it run by typing inside julia:    

```julia
include("free_fall.jl")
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