repo_root = readchomp(Cmd(`git rev-parse --show-toplevel`; dir = @__DIR__))
import Pkg;
Pkg.activate(String(repo_root))
cd(joinpath(repo_root, "mmdb_to_julia"))
include("jl_folder_to_qmd.jl")

extras = "./AnalyticalSolution/qmd_extras/"

jl_folder_to_qmd(
    "./AnalyticalSolution/julia/", "./AnalyticalSolution/qmd/AnalyticalSolution.qmd";
    title = "Making MathModDB Executable",
    subtitle = "Analytical solutions from the MaRDI knowledge graph, in Julia/ModelingToolkit",

    # replaced by run_all_tasks.jl at the end
    exclude = ["Run_All.jl"],

    extra_first = [
        extras * "html_output.jl",
        extras * "execute_wrapper.jl",
        extras * "get_computational_tasks.jl",
    ],
    extra_last = [extras * "run_all_tasks.jl"],

    transforms = [
        # execute() -> _execute_impl(), passing `interactive` on
        "Execute.jl" => (
            "function execute(qid::String)" =>
            "function _execute_impl(qid::String; interactive::Bool = true)"
        ),
        "Execute.jl" => (
            r"(evaluate_solution\([^()]*?\bsolutions)\s*\)" =>
            s"\1;\n        interactive = interactive\n    )"
        ),

        # evaluate_solution(): accept `interactive`, wait for ENTER only then
        "evaluate_solution.jl" => (
            r"(function evaluate_solution\([^()]*?solutions::Vector\{<:NamedTuple\})\s*\)" =>
            s"\1;\n    interactive::Bool = true\n)"
        ),
        "evaluate_solution.jl" => (
            r"^([ \t]*)gui\(\)\n[ \t]*println\(prompt\)\n[ \t]*readline\(\)"m =>
            s"\1if interactive\n\1    println(prompt)\n\1    readline()\n\1end"
        ),

        # smaller images
        "*" => ("Plots.default(dpi = 300)" => "Plots.default(dpi = 150)"),

        # formula and symbols as MathJax math
        "*" => (
            raw"""println("  defining formula: ", sol.formula)""" =>
            raw"""println("  defining formula: \\(", sol.formula, "\\)")"""
        ),
        "*" => (
            raw"""println("    ", s.symbol, " -> ", represents_str)""" =>
            raw"""println("    \\(", s.symbol, "\\)", " -> ", represents_str)"""
        ),
    ],
)
