A simple, yet instructive, use case how MTK can be used to solve a single ODE.

https://portal.mardi4nfdi.de/wiki/Item:Q6675406

Type inside julia the next two commands

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__)) 
cd(joinpath(repo_root, "mmdb_to_julia/FreeFall/julia"))
```
and then let it run by typing inside julia
    
```julia
include("free_fall.jl")
```