#----------------------------------------------------------------------
# Build a .qmd literate notebook from every .jl file in a folder.
#
# What it does automatically:
#   - one code chunk per .jl file, in alphabetical order, titled by filename
#   - collects all `using`/`import` lines across files into one
#     deduplicated "Setup" chunk at the top
#   - rewrites bare `include("file.jl")` calls to
#     `include("<include_dir>file.jl")`, since the .qmd is assumed to
#     live one level up from the folder holding the .jl files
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
)
    jl_files = sort(filter(f -> endswith(f, ".jl"), readdir(folder)))
    isempty(jl_files) && error("No .jl files found in $folder")

    import_pattern = r"^\s*(using|import)\s+.+$"
    include_pattern = r"include\(\"([^\"/\\]+\.jl)\"\)"

    setup_lines = String[]
    per_file_content = Dict{String,String}()

    for file in jl_files
        raw = read(joinpath(folder, file), String)
        lines = split(raw, "\n"; keepempty = true)

        kept = String[]
        for line in lines
            if occursin(import_pattern, line)
                stripped = strip(line)
                stripped in setup_lines || push!(setup_lines, stripped)
            else
                push!(kept, line)
            end
        end

        content = join(kept, "\n")
        content = replace(content, include_pattern => SubstitutionString("include(\"$(include_dir)\\1\")"))

        per_file_content[file] = strip(content) * "\n"
    end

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
    println(io, "        </style>")
    println(io, "engine: $engine")
    println(io, "---")
    println(io)

    if !isempty(setup_lines)
        println(io, "## Setup")
        println(io)
        println(io, "```{julia}")
        for l in setup_lines
            println(io, l)
        end
        println(io, "```")
        println(io)
    end

    for file in jl_files
        name = splitext(file)[1]
        content = per_file_content[file]
        isempty(strip(content)) && continue

        println(io, "## ", name)
        println(io)
        println(io, "```{julia}")
        print(io, content)
        println(io, "```")
        println(io)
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