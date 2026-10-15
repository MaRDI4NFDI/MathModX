# Installation
From the repo and inside julia run:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
Pkg.add("IJulia")
```

To start the notebook run:
```julia
using IJulia
jupyterlab(dir = joinpath(repo_root, "mmdb_to_julia", "AnalyticalSolution", "ipynb"))
```

If asked to install jupyter via Conda, give y