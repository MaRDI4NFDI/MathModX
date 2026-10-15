# Execute    
From the location of the mmdb_applications git repository run in bash:

```bash
julia mmdb_to_julia/build_analytical_solution_qmd.jl

quarto render mmdb_to_julia/AnalyticalSolution/qmd/AnalyticalSolution.qmd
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
