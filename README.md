# Setup
Clone repository
```bash
git clone https://github.com/MaRDI4NFDI/mmdb_applications.git
```

Install julia on Windows
```bash
winget install --name Julia --id 9NJNWW8PVKMN -e -s msstore
```

Install Quarto on Windows
```bash
winget install -e --id Posit.Quarto
```

# Run
Activate project/environment to MMDB_applications within julia:
```julia
repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir=@__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
```

# Examples and their MathModDB entries
Subfolders of `mmdb_to_julia/` and the corresponding items on the
[MaRDI portal](https://portal.mardi4nfdi.de/wiki/MathModDB).

| Subfolder | MathModDB QID(s) | Notes |
|---|---|---|
| AnalyticalSolution | [Q6775627](https://portal.mardi4nfdi.de/wiki/Item:Q6775627), [Q6830767](https://portal.mardi4nfdi.de/wiki/Item:Q6830767), [Q6821156](https://portal.mardi4nfdi.de/wiki/Item:Q6821156), [Q6821442](https://portal.mardi4nfdi.de/wiki/Item:Q6821442), [Q6821441](https://portal.mardi4nfdi.de/wiki/Item:Q6821441), [Q6822166](https://portal.mardi4nfdi.de/wiki/Item:Q6822166), [Q6822174](https://portal.mardi4nfdi.de/wiki/Item:Q6822174) | generic; all computational tasks with an analytical solution (found by `Run_All.jl`) |
| FreeFall | [Q6675405](https://portal.mardi4nfdi.de/wiki/Item:Q6675405) (vacuum), [Q6675406](https://portal.mardi4nfdi.de/wiki/Item:Q6675406) (air drag) | |
| HeatEquation | | |
| Pendulum | [Q6821405](https://portal.mardi4nfdi.de/wiki/Item:Q6821405), [Q6821153](https://portal.mardi4nfdi.de/wiki/Item:Q6821153) (small angle), [Q6822091](https://portal.mardi4nfdi.de/wiki/Item:Q6822091) (damped), [Q6822168](https://portal.mardi4nfdi.de/wiki/Item:Q6822168) (damped, driven), task [Q6821444](https://portal.mardi4nfdi.de/wiki/Item:Q6821444) | |
| PlateWithHole | task [Q6775627](https://portal.mardi4nfdi.de/wiki/Item:Q6775627) | |
| RotatingCylinders | task [Q6830767](https://portal.mardi4nfdi.de/wiki/Item:Q6830767), formula [Q6830685](https://portal.mardi4nfdi.de/wiki/Item:Q6830685) | |
| SIR_Infection | [Q6675169](https://portal.mardi4nfdi.de/wiki/Item:Q6675169) | |
| TravelingSalesman | | |
