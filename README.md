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
