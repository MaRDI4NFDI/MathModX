#----------------------------------------------------------------------
# Build a .qmd literate notebook from every .jl file in a folder.
# The .jl files themselves are never modified.
#
# What it does automatically:
#   - one code chunk per .jl file, in alphabetical order, titled by filename
#     (files in `exclude` are left out, files in `last` are moved to the end)
#   - collects all `using`/`import` lines across files into one
#     deduplicated "Setup" chunk at the top, preceded by `setup_prelude`
#   - rewrites bare `include("file.jl")` calls to
#     `include("<include_dir>file.jl")`, since the .qmd is assumed to
#     live one level up from the folder holding the .jl files
#   - applies `transforms` to the text of the chunks (see below)
#   - adds chunks from files outside the folder: `extra_first` right after
#     Setup, `extra_last` at the very end (their includes are not rewritten)
#   - loads MathJax unconditionally (Quarto does not detect math that is
#     only produced at runtime) and lets it process <pre> blocks carrying
#     the class "mathjax-process"
#
# transforms: a list of  file => (pattern => replacement)  entries, e.g.
#     "Execute.jl" => ("function execute(" => "function _execute_impl(")
#     "*"          => (r"dpi = \d+" => "dpi = 150")       # every file
# pattern is a String or Regex, replacement a String or s"..." string.
# A transform that matches nothing produces a warning.
#
# What it does NOT do (needs manual review afterward):
#   - splitting a single file into multiple chunks
#   - flagging suspected bugs via callout-warning
#   - consolidating duplicate `const` declarations
#   - writing prose/explanation between chunks
#----------------------------------------------------------------------

function jl_folder_to_qmd(
    folder::String,
    output::String;
    title::String = "Notebook",
    subtitle::Union{String,Nothing} = nothing,
    engine::String = "julia",
    embed_resources::Bool = true,
    include_dir::String = "../julia/",
    exclude::Vector{String} = String[],
    last::Vector{String} = String[],
    transforms::Vector = [],
    extra_first::Vector{String} = String[],
    extra_last::Vector{String} = String[],
    setup_prelude::Vector{String} = ["ENV[\"GKSwstype\"] = \"100\""],
    mathjax::Bool = true,
)
    jl_files = sort(filter(f -> endswith(f, ".jl"), readdir(folder)))
    isempty(jl_files) && error("No .jl files found in $folder")

    for f in vcat(exclude, last)
        f in jl_files || @warn "jl_folder_to_qmd: '$f' not found in $folder"
    end

    jl_files = filter(f -> !(f in exclude), jl_files)
    last_files = filter(f -> f in jl_files, last)
    jl_files = vcat(filter(f -> !(f in last_files), jl_files), last_files)

    import_pattern = r"^\s*(using|import)\s+.+$"
    include_pattern = r"include\(\"([^\"/\\]+\.jl)\"\)"

    setup_lines = String[]

    # Moves using/import lines into setup_lines, returns the rest.
    function hoist_imports(raw)
        raw = replace(raw, "\r\n" => "\n")
        kept = String[]
        for line in split(raw, "\n"; keepempty = true)
            if occursin(import_pattern, line)
                stripped = strip(line)
                stripped in setup_lines || push!(setup_lines, stripped)
            else
                push!(kept, line)
            end
        end
        return join(kept, "\n")
    end

    matched = falses(length(transforms))
    per_file_content = Dict{String,String}()

    for file in jl_files
        content = hoist_imports(read(joinpath(folder, file), String))

        for (i, (target, rule)) in enumerate(transforms)
            (target == "*" || target == file) || continue
            if occursin(rule.first, content)
                content = replace(content, rule.first => rule.second)
                matched[i] = true
            end
        end

        content = replace(content, include_pattern => SubstitutionString("include(\"$(include_dir)\\1\")"))

        per_file_content[file] = strip(content) * "\n"
    end

    for (i, (target, rule)) in enumerate(transforms)
        matched[i] || @warn "jl_folder_to_qmd: transform matched nothing" file = target pattern = rule.first
    end

    extra_content(path) = strip(hoist_imports(read(path, String))) * "\n"
    first_chunks = [splitext(basename(p))[1] => extra_content(p) for p in extra_first]
    last_chunks  = [splitext(basename(p))[1] => extra_content(p) for p in extra_last]

    io = IOBuffer()

    println(io, "---")
    println(io, "title: \"$title\"")
    subtitle === nothing || println(io, "subtitle: \"$subtitle\"")
    println(io, "format:")
    println(io, "  html:")
    embed_resources && println(io, "    embed-resources: true")
    println(io, "    page-layout: full")
    println(io, "    include-in-header:")
    println(io, "      text: |")
    println(io, "        <style>")
    println(io, "          .cell-output, .cell-output-display, .output_area, .jp-OutputArea-output {")
    println(io, "            max-height: none !important;")
    println(io, "            overflow: visible !important;")
    println(io, "          }")
    println(io, "          img {")
    println(io, "            max-width: 100% !important;")
    println(io, "            height: auto !important;")
    println(io, "          }")
    println(io, "        </style>")
    if mathjax
        println(io, "        <script>")
        println(io, "          window.MathJax = { options: { processHtmlClass: 'mathjax-process' } };")
        println(io, "        </script>")
        println(io, "        <script id=\"MathJax-script\" async")
        println(io, "          src=\"https://cdnjs.cloudflare.com/ajax/libs/mathjax/3.2.2/es5/tex-mml-chtml.min.js\">")
        println(io, "        </script>")
    end
    println(io, "engine: $engine")
    println(io, "---")
    println(io)

    function write_chunk(name, content)
        isempty(strip(content)) && return
        println(io, "## ", name)
        println(io)
        println(io, "```{julia}")
        print(io, content)
        println(io, "```")
        println(io)
    end

    if !isempty(setup_lines) || !isempty(setup_prelude)
        write_chunk("Setup", join(vcat(setup_prelude, setup_lines), "\n") * "\n")
    end

    for (name, content) in first_chunks
        write_chunk(name, content)
    end

    for file in jl_files
        write_chunk(splitext(file)[1], per_file_content[file])
    end

    for (name, content) in last_chunks
        write_chunk(name, content)
    end

    write(output, String(take!(io)))
    println("Wrote $output from $(length(jl_files)) file(s).")
end

# Example:
# jl_folder_to_qmd(
#     "path/to/julia",
#     "output.qmd";
#     title = "My Notebook",
#     subtitle = "A subtitle here",
# )
