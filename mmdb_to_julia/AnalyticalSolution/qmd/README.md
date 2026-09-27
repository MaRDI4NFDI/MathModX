# Execute    
From ....mmdb_to_julia/AnalyticalSolution/qmd  in julia run:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
cd(joinpath(repo_root, "mmdb_to_julia"))
include("jl_folder_to_qmd.jl")
jl_folder_to_qmd(
    "./AnalyticalSolution/julia/", "./AnalyticalSolution/qmd/AnalyticalSolution_2.qmd";
    title = "Making MathModDB Executable",
    subtitle = "Analytical solutions from the MaRDI knowledge graph, in Julia/ModelingToolkit")
```

Update analytical solution qmd file so that e.g. adds computational tasks with analytical solution to be executed,
from ....mmdb_to_julia/AnalyticalSolution/qmd in command line run: 
```bash
python update_analytical_solution_qmd.py    
```

From ....mmdb_to_julia/AnalyticalSolution/qmd in command line run: 

```bash
quarto render AnalyticalSolution_2.qmd  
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
