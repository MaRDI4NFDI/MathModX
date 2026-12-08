# =======================================================
# One-off helper: print the PID / QID of every property and item
# the codes use. The codes work with fixed IDs (written directly into
# helpers_wikibase.jl and the get_*.jl files); this helper lets you check them
# against the portal. Several IDs may share one label
# (duplicates on the portal) -- all of them are listed.
#
#   include("find_ids.jl")
# =======================================================
include("helpers_wikibase.jl")

const FIND_API = "https://portal.mardi4nfdi.de/w/api.php"

function find_ids(label::String, kind::String)   # kind = "property" or "item"
    hits = Tuple{String,String}[]
    url = FIND_API *
          "?action=wbsearchentities" *
          "&search=" * replace(label, " " => "%20") *
          "&language=en&type=" * kind *
          "&limit=50&format=json"
    body = http_get_json(url)
    for r in get(body, :search, [])
        lab = String(get(r, :label, ""))
        lowercase(strip(lab)) == lowercase(label) || continue
        push!(hits, (String(r.id), String(get(r, :description, ""))))
    end
    return hits
end

function print_ids()
    println("--- properties ---")
    for l in ["object has role", "defining formula", "in defining formula",
              "symbol represents", "number of values"]
        for (id, d) in find_ids(l, "property")
            println(rpad(l, 22), id, "   ", d)
        end
    end
    println("--- items (roles) ---")
    for l in ["input", "output", "parameter", "constant", "constraint",
              "analytical solution", "governing equation", "initial condition"]
        for (id, d) in find_ids(l, "item")
            println(rpad(l, 22), id, "   ", d)
        end
    end
end

print_ids()
nothing
