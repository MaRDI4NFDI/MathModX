# Execute    
From ....mmdb_to_julia/PlateWithHole/qmd in command line run: 

```bash
quarto render PlateWithHole.qmd  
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
