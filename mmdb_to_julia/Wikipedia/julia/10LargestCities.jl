using HTTP
using JSON3
using DataFrames

# 1. Define the Wikidata SPARQL endpoint
const WIKIDATA_LIMIT = "https://query.wikidata.org/sparql"

# 2. Write your SPARQL query
# This query gets cities, their populations, and returns them sorted descending
query = """
SELECT ?cityLabel ?population WHERE {
  ?city wdt:P31 wd:Q515;          # Instance of city
        wdt:P1082 ?population.   # Population
  SERVICE wikibase:label { bd:serviceParam wikibase:language "[AUTO_LANGUAGE],en". }
}
ORDER BY DESC(?population)
LIMIT 10
"""

# 3. Configure headers (Crucial: User-Agent and Accept type)
headers = [
    "User-Agent" => "JuliaWikidataClient/1.0 (your-email@example.com)", 
    "Accept" => "application/sparql-results+json"
]

# 4. Make the HTTP GET request
response = HTTP.get(WIKIDATA_LIMIT, headers, query = Dict("query" => query))

# 5. Parse the JSON response
data = JSON3.read(response.body)

# 6. Extract results into a DataFrame
bindings = data.results.bindings

# Transform the raw JSON bindings into a clean DataFrame
df = DataFrame(
    City = [b.cityLabel.value for b in bindings],
    Population = [parse(Int, b.population.value) for b in bindings]
)

# Display the results
println(df)