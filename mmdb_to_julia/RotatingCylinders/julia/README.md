# Making MathModDB executable

### Developing a general Julia/MTK code to deal with analytical solutions in MathModDB where available

# Setup
Run inside julia the next two commands:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
cd(joinpath(repo_root, "mmdb_to_julia/RotatingCylinders/julia"))
```

add in julia
```julia
using CondaPkg
CondaPkg.add("sympy")
CondaPkg.add("antlr-python-runtime"; version="4.11.*")
```

# Execute
Let it run by typing inside julia:    

```julia
include("rotating_cylinders_velocity_field(Q6830685).jl")
include("rotating_cylinders_velocity_field_latex_to_symbolics(Q6830685).jl")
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
Pkg.add("PythonCall")
```

