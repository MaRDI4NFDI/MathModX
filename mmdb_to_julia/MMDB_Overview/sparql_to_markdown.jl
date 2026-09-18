#----------------------------------------------------------------------
# Run a SPARQL query against a Wikibase Query Service and render the
# results as a Markdown table.
#
# Verified endpoints:
#   MaRDI/MathModDB : https://query.portal.mardi4nfdi.de/sparql
#   Wikidata        : https://query.wikidata.org/sparql
#----------------------------------------------------------------------
# import Pkg;
# Pkg.activate(String(repo_root))
# cd(joinpath(repo_root, "mmdb_to_julia/MMDB_Overview"))
# include("sparql_to_markdown.jl")
using HTTP
using JSON3

"""
    sparql_query(endpoint, query; user_agent) -> JSON3.Object

Run `query` against a SPARQL `endpoint` and return the parsed
`application/sparql-results+json` response.
"""
function sparql_query(
    endpoint::String,
    query::String;
    user_agent::String = "JuliaSparqlClient/1.0 (your-email@example.com)",
)
    headers = [
        "User-Agent" => user_agent,
        "Accept"     => "application/sparql-results+json",
    ]
    response = HTTP.get(endpoint, headers; query = Dict("query" => query))
    return JSON3.read(response.body)
end

"""
    sparql_to_markdown_table(data; as_links = true, extra_columns = ["tested"]) -> String

Convert a parsed SPARQL JSON result (as returned by `sparql_query`) into
a Markdown pipe table. Column order follows `data.head.vars`, followed by
any `extra_columns` — these are appended as extra headers with every
cell left blank (e.g. a "tested" column meant to be checked off by hand
after reviewing each row, not populated from the query). When
`as_links` is true, `uri`-typed values are rendered as
`[label](uri)` — with `label` the URI's last path segment (e.g. a QID)
— instead of the raw URI text; everything else is shown as plain text,
with literal `|` characters escaped so they don't break the table.
Missing/unbound values (common with `OPTIONAL` in the query) render as
an empty cell.
"""
function sparql_to_markdown_table(
    data;
    as_links::Bool = true,
    extra_columns::Vector{String} = ["tested"],
)
    vars = String.(data.head.vars)
    bindings = data.results.bindings
    columns = vcat(vars, extra_columns)

    function format_cell(binding, var)
        key = Symbol(var)
        haskey(binding, key) || return ""
        cell = binding[key]
        value = String(cell.value)
        if as_links && get(cell, :type, "") == "uri"
            label = split(value, "/")[end]
            return "[$label]($value)"
        end
        return replace(value, "|" => "\\|")
    end

    header    = "| " * join(columns, " | ") * " |"
    separator = "| " * join(fill("---", length(columns)), " | ") * " |"
    rows = [
        "| " * join(
            vcat([format_cell(b, v) for v in vars], fill("", length(extra_columns))),
            " | ",
        ) * " |"
        for b in bindings
    ]

    return join(vcat(header, separator, rows), "\n")
end

#----------------------------------------------------------------------
# Example usage — adjust `endpoint` and `query` for your own case.
# This runs every time the file is `include`d (from the REPL or as a
# script) rather than only when run directly, so nothing is skipped in
# an interactive session.
#----------------------------------------------------------------------
endpoint = "https://query.portal.mardi4nfdi.de/sparql"

query = """
SELECT DISTINCT ?computational_taskLabel ?computational_task ?analytical_solutionLabel ?analytical_solution
WHERE {
  ?computational_task wdt:P31 wd:Q6534247 ;
        wdt:P1495 wd:Q6534265 .

  ?computational_task p:P1560 ?stmt .
  ?stmt ps:P1560 ?analytical_solution ;
        ?qualProp wd:Q6775641 .

  FILTER(REGEX(STR(?qualProp), "^https://portal\\\\.mardi4nfdi\\\\.de/prop/qualifier/P[0-9]+\$"))

  OPTIONAL { ?computational_task rdfs:label ?computational_taskLabel . FILTER(LANG(?computational_taskLabel) = "en") }
  OPTIONAL { ?analytical_solution rdfs:label ?analytical_solutionLabel . FILTER(LANG(?analytical_solutionLabel) = "en") }
}
ORDER BY ?computational_taskLabel
"""

data = sparql_query(endpoint, query)
md = sparql_to_markdown_table(data)

write("results.md", md)
println(md)
