## Analytical solution for the "plate with a hole" problem using Kirsch's equations

# Setup
Run inside julia the next commands:

```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
cd(joinpath(repo_root, "mmdb_to_julia/PlateWithHole"))
```


# Execute
Let it run by typing inside julia:    
```julia
include("PlateWithHole.jl")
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
Pkg.add("LaTeXStrings")
```


Computational task: https://portal.mardi4nfdi.de/wiki/Item:Q6775627

Note that parameters are assigned numeric values while inputs are assigned minimum and maximum values, number of values

For JSON export of this Wikibase item, go to https://portal.mardi4nfdi.de/wiki/Special:EntityData/Q6775627.json where the respective values can be found

numeric value: P1566 -> 0 -> datavalue -> value -> amount

minimum value: P1614

maximum value: P1615

number of values: P2640