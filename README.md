# Setup
Clone repository
```bash
git clone https://github.com/MaRDI4NFDI/mmdb_applications.git
```
Install Quarto
```bash
winget install -e --id Posit.Quarto
```

# Run
In the main git folder MMDB_application and within Julia run:
```julia
import Pkg;
Pkg.instantiate()
```

In command line run: 
```bash
quarto render AnalyticalSolution.qmd  
```