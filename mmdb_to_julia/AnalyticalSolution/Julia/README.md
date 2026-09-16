# Making MathModDB executable

### Developing a general Julia/MTK code to deal with analytical solutions in MathModDB where available

    julia> cd(raw"C:\Users\schmidt\Documents\MMDB_Applications\mmdb_to_julia\AnalyticalSolution")

or equivalently to the command above type inside julia the next two commands

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__)) 
cd(joinpath(repo_root, "mmdb_to_julia/AnalyticalSolution"))
```
and then let it run by typing inside julia
    
```julia
include("Execute.jl")
```

Next things to be done in Sep 2026

* get_formula.jl: Get LaTex formula from "defining formulation" for given API and QID

* get_symbols.jl: Get LaTex symbols from "in defining formulation" for given API and QID for use in symbolic Julia/MTK
