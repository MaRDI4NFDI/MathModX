#!/usr/bin/env python3
"""
update_analytical_solution_qmd.py

Patches AnalyticalSolution_2.qmd so that:

  1. A "## get_computational_tasks" section is inserted before
     "## latex_to_function", defining
     get_computational_tasks_with_analytical_solutions() (runs a SPARQL
     query and returns every computational task that has an analytical
     solution).

  2. A "## Run all computational tasks" section is appended at the end,
     calling execute(qid; interactive = false) for each of those tasks.

  3. execute() and evaluate_solution() take an interactive::Bool = true
     keyword, so a manual execute("Q...") still pauses between plots
     (readline()), while the batch loop passes interactive = false and
     runs straight through.

  4. Every QID execute() prints -- as "(Q123)" or a quoted "Q123" argument
     -- becomes a clickable link to that item's MaRDI portal page.
     execute()'s body is renamed to _execute_impl(), and a thin execute()
     wrapper captures its printed output via redirect_stdout(), linkifies
     it, and displays it as HTML. flush_captured_output() lets code still
     running inside that captured region (evaluate_solution.jl, right
     before each display(plt)) show what's been printed so far, so each
     solution's text appears directly above its own figure instead of
     all being dumped at the end.

  5. ENV["GKSwstype"] = "100" is set at the top of the Setup chunk, before
     `using Plots` -- GR picks its default (interactive) workstation type
     the moment it's loaded, so this has to happen before that, not later.

Usage:
    python3 update_analytical_solution_qmd.py [path/to/file.qmd]

A timestamped backup is written before any change. Safe to re-run.
"""

import sys
import shutil
import datetime
from pathlib import Path

DEFAULT_CANDIDATES = [
    "AnalyticalSolution_2.qmd",
    "Analytical_Solution_2.qmd",
]

INSERT_BEFORE_MARKER = "## latex_to_function"

GET_TASKS_HEADER = "## get_computational_tasks"
RUN_HEADER = "## Run all computational tasks"

GET_COMPUTATIONAL_TASKS_SECTION = r'''## get_computational_tasks

```{julia}
include("../julia/wikibase_helpers.jl")

const query_api = "https://query.portal.mardi4nfdi.de/sparql"

const computational_tasks_with_analytical_solutions_query = """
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

function get_computational_tasks_with_analytical_solutions(
    query_api::String = query_api,
    query::String = computational_tasks_with_analytical_solutions_query
)
    url = query_api * "?query=" * HTTP.escapeuri(query) * "&format=json"

    body = http_get_json(url)

    results  = get(body, :results, nothing)
    bindings = results === nothing ? nothing : get(results, :bindings, nothing)
    bindings === nothing && return NamedTuple[]

    tasks = NamedTuple[]
    seen  = Set{String}()

    for binding in bindings
        task = get(binding, :computational_task, nothing)
        task === nothing && continue

        uri = get(task, :value, nothing)
        uri === nothing && continue

        m = match(r"Q[0-9]+$", uri)
        m === nothing && continue
        qid = String(m.match)

        qid in seen && continue
        push!(seen, qid)

        label_field = get(binding, :computational_taskLabel, nothing)
        label = label_field === nothing ? qid : String(get(label_field, :value, qid))

        push!(tasks, (qid = qid, label = label))
    end

    return tasks
end
```

'''

RUN_SECTION = r'''
## Run all computational tasks

```{julia}
# Defensive include: safe to re-run this chunk on its own (e.g. after a
# kernel restart) even though execute() is already defined by "## Execute".
include("../julia/Execute.jl")

tasks = get_computational_tasks_with_analytical_solutions()

println("Found ", length(tasks), " computational task(s) with an analytical solution:")
for t in tasks
    println("- ", t.label, " (", t.qid, ")")
end
println()

for t in tasks
    println("=" ^ 70)
    println("Running execute(\"", t.qid, "\")  -- ", t.label)
    println("=" ^ 70)

    try
        execute(t.qid; interactive = false); nothing
    catch err
        @error "execute(\"$(t.qid)\") failed" exception = (err, catch_backtrace())
    end
end
```
'''

# Each entry: (description, old_text, new_text, expected_count[, already_marker]).
INTERACTIVE_PATCHES = [
    (
        "execute() signature: add interactive::Bool = true",
        "function execute(qid::String)",
        "function execute(qid::String; interactive::Bool = true)",
        1,
    ),
    (
        "execute(): pass interactive through to evaluate_solution(...)",
        "    evaluate_solution(\n"
        "        label,\n"
        "        qid,\n"
        "        parameters,\n"
        "        inputs,\n"
        "        outputs,\n"
        "        solutions\n"
        "    )",
        "    evaluate_solution(\n"
        "        label,\n"
        "        qid,\n"
        "        parameters,\n"
        "        inputs,\n"
        "        outputs,\n"
        "        solutions;\n"
        "        interactive = interactive\n"
        "    )",
        1,
    ),
    (
        "evaluate_solution() signature: add interactive::Bool = true",
        "function evaluate_solution(\n"
        "    task_label::String,\n"
        "    task_qid::String,\n"
        "    parameters::Vector{<:NamedTuple{(:label, :qid, :value)}},\n"
        "    inputs::Vector{<:NamedTuple{(:label, :qid, :min, :max, :n_values)}},\n"
        "    outputs::Vector{<:NamedTuple{(:label, :qid)}},\n"
        "    solutions::Vector{<:NamedTuple}\n"
        ")",
        "function evaluate_solution(\n"
        "    task_label::String,\n"
        "    task_qid::String,\n"
        "    parameters::Vector{<:NamedTuple{(:label, :qid, :value)}},\n"
        "    inputs::Vector{<:NamedTuple{(:label, :qid, :min, :max, :n_values)}},\n"
        "    outputs::Vector{<:NamedTuple{(:label, :qid)}},\n"
        "    solutions::Vector{<:NamedTuple};\n"
        "    interactive::Bool = true\n"
        ")",
        1,
    ),
    (
        "evaluate_solution(): guard readline() with `if interactive`, never pop up a "
        "native plot window",
        "            display(plt)\n"
        "            gui()\n"
        "            println(prompt)\n"
        "            readline()",
        "            display(plt)\n"
        "            if interactive\n"
        "                println(prompt)\n"
        "                readline()\n"
        "            end",
        2,
        "            if interactive\n",
    ),
    (
        "evaluate_solution(): remove leftover gui() from an already-guarded block",
        "            if interactive\n"
        "                gui()\n"
        "                println(prompt)\n"
        "                readline()\n"
        "            end",
        "            if interactive\n"
        "                println(prompt)\n"
        "                readline()\n"
        "            end",
        2,
    ),
    (
        "Run section: pass interactive = false in the batch execute(t.qid) call",
        "        execute(t.qid)",
        "        execute(t.qid; interactive = false)",
        1,
    ),
    (
        "Run section: append '; nothing' to suppress execute(...)'s return value",
        "        execute(t.qid; interactive = false)\n",
        "        execute(t.qid; interactive = false); nothing\n",
        1,
    ),
    (
        'Setup chunk: set ENV["GKSwstype"] = "100" before `using Plots`',
        "## Setup\n\n```{julia}\nusing Symbolics\n",
        "## Setup\n\n```{julia}\n"
        'ENV["GKSwstype"] = "100"  # headless GR -- must be set before Plots/GR loads\n'
        "using Symbolics\n",
        1,
        'ENV["GKSwstype"] = "100"',
    ),
]

QID_LINK_HELPERS_MARKER = "struct RawHTML"

API_CONST_LINE = 'const api = "https://portal.mardi4nfdi.de/w/api.php"'

QID_LINK_HELPERS = r'''

# Every QID execute() prints -- "(Q123)" or a quoted "Q123" argument -- is
# turned into a clickable link to that item's MaRDI portal page.

struct RawHTML
    content::String
end
Base.show(io::IO, ::MIME"text/html", x::RawHTML) = print(io, x.content)

function html_escape(s::String)
    s = replace(s, "&" => "&amp;")
    s = replace(s, "<" => "&lt;")
    s = replace(s, ">" => "&gt;")
    return s
end

function linkify_qids(text::String)
    escaped = html_escape(text)
    escaped = replace(
        escaped,
        r"\((Q[0-9]+)\)" =>
            s"(<a href=\"https://portal.mardi4nfdi.de/wiki/Item:\1\" target=\"_blank\">\1</a>)",
    )
    escaped = replace(
        escaped,
        r"\"(Q[0-9]+)\"" =>
            s"\"<a href=\"https://portal.mardi4nfdi.de/wiki/Item:\1\" target=\"_blank\">\1</a>\"",
    )
    return escaped
end
'''

FLUSH_HELPER_MARKER = "function flush_captured_output()"

FLUSH_HELPER_BLOCK = r'''
const _CAPTURE_PIPE = Ref{Any}(nothing)

function flush_captured_output()
    try
        pipe = _CAPTURE_PIPE[]
        pipe === nothing && return
        flush(stdout)
        eof(pipe)  # bytesavailable() alone never triggers a real read of
                   # the pipe -- eof() does, and only blocks briefly here
                   # since callers always print something first.
        bytesavailable(pipe) == 0 && return
        chunk = String(readavailable(pipe))
        isempty(chunk) && return
        display(RawHTML(
            "<pre style=\"white-space: pre-wrap; font-family: inherit;\">" *
            linkify_qids(chunk) *
            "</pre>"
        ))
    catch
        # best-effort only -- never abort the task currently running
    end
end
'''

EXECUTE_IMPL_RENAME_OLD = (
    "function execute(qid::String; interactive::Bool = true)\n"
    "    println()\n"
    '    println("API of MathModDB knowledge graph:")'
)
EXECUTE_IMPL_RENAME_NEW = (
    "function _execute_impl(qid::String; interactive::Bool = true)\n"
    "    println()\n"
    '    println("API of MathModDB knowledge graph:")'
)

EXECUTE_IMPL_MARKER = "function _execute_impl(qid::String; interactive::Bool = true)"

EXECUTE_WRAPPER_MARKER = "flush(wr)\n        redirect_stdout(old_stdout)"

# redirect_stdout() (no do-block) returns a real Pipe -- redirect_stdout(io)
# do...end doesn't accept a plain IOBuffer. _CAPTURE_PIPE exposes the read
# end so flush_captured_output() can be called mid-flight from
# evaluate_solution.jl, right before each plot. flush(wr) has to happen
# BEFORE redirect_stdout(old_stdout) restores the original stdout --
# otherwise the final flush_captured_output() call flushes the wrong
# stream and silently drops anything printed by a task that errors before
# reaching evaluate_solution().
EXECUTE_WRAPPER = r'''function execute(qid::String; interactive::Bool = true)
    old_stdout = stdout
    rd, wr = redirect_stdout()
    _CAPTURE_PIPE[] = rd
    result = nothing
    try
        result = _execute_impl(qid; interactive = interactive)
    finally
        flush(wr)
        redirect_stdout(old_stdout)
        close(wr)
        flush_captured_output()
        _CAPTURE_PIPE[] = nothing
    end
    return result
end

'''

# The Run section's per-task banner was a plain println(), so its quoted
# QID stayed plain text even after the fixes above -- route it through the
# same linkify_qids helper.
OLD_RUN_BANNER = (
    "for t in tasks\n"
    '    println("=" ^ 70)\n'
    '    println("Running execute(\\"", t.qid, "\\")  -- ", t.label)\n'
    '    println("=" ^ 70)\n'
    "\n"
    "    try"
)
NEW_RUN_BANNER = (
    "for t in tasks\n"
    "    banner = string(\n"
    '        "=" ^ 70, "\\n",\n'
    '        "Running execute(\\"", t.qid, "\\")  -- ", t.label, "\\n",\n'
    '        "=" ^ 70,\n'
    "    )\n"
    "    display(RawHTML(\n"
    '        "<pre style=\\"white-space: pre-wrap; font-family: inherit;\\">" *\n'
    "        linkify_qids(banner) *\n"
    '        "</pre>"\n'
    "    ))\n"
    "\n"
    "    try"
)


def apply_patch(text, description, old, new, expected_count, already_marker=None):
    """
    Replace `old` with `new` in `text`. Checks `old` first (not `new`,
    which for some patches is a substring of `old` and would otherwise
    look "already applied" before it actually is). `already_marker`
    (defaults to `new`) is what's checked once `old` is gone, to report
    "already applied" vs a genuine mismatch.
    """
    if text.count(old) > 0:
        return text.replace(old, new, expected_count), "applied"

    marker = new if already_marker is None else already_marker
    if text.count(marker) > 0:
        return text, "already"

    return text, "mismatch"


def find_target_file(cli_arg):
    if cli_arg:
        p = Path(cli_arg)
        if not p.exists():
            sys.exit(f"error: file not found: {p}")
        return p

    for name in DEFAULT_CANDIDATES:
        p = Path(name)
        if p.exists():
            return p

    sys.exit(
        "error: could not find AnalyticalSolution_2.qmd or "
        "Analytical_Solution_2.qmd in the current directory.\n"
        "Pass the path explicitly: python3 update_analytical_solution_qmd.py path/to/file.qmd"
    )


def main():
    cli_arg = sys.argv[1] if len(sys.argv) > 1 else None
    target = find_target_file(cli_arg)

    text = target.read_text(encoding="utf-8")

    already_has_tasks = GET_TASKS_HEADER in text
    already_has_run = RUN_HEADER in text

    if INSERT_BEFORE_MARKER not in text and not already_has_tasks:
        sys.exit(
            f"error: could not find the marker '{INSERT_BEFORE_MARKER}' in {target}.\n"
            "The file structure may have changed -- insert the "
            "'## get_computational_tasks' section manually."
        )

    new_text = text
    mismatches = []

    if not already_has_tasks:
        new_text = new_text.replace(
            INSERT_BEFORE_MARKER, GET_COMPUTATIONAL_TASKS_SECTION + INSERT_BEFORE_MARKER, 1
        )
        print(f"Inserted '{GET_TASKS_HEADER}' section before '{INSERT_BEFORE_MARKER}'.")
    else:
        print(f"'{GET_TASKS_HEADER}' section already present -- left unchanged.")

    if not already_has_run:
        if not new_text.endswith("\n"):
            new_text += "\n"
        new_text += RUN_SECTION
        print(f"Appended '{RUN_HEADER}' section at the end of the file.")
    else:
        print(f"'{RUN_HEADER}' section already present -- left unchanged.")

    print()
    print("Threading interactive::Bool through execute()/evaluate_solution():")

    for patch_spec in INTERACTIVE_PATCHES:
        description, old, new, expected_count = patch_spec[:4]
        already_marker = patch_spec[4] if len(patch_spec) > 4 else None
        new_text, status = apply_patch(new_text, description, old, new, expected_count, already_marker)
        if status == "applied":
            print(f"  [applied]  {description}")
        elif status == "already":
            print(f"  [skipped]  {description} (already present)")
        else:
            print(f"  [MISMATCH] {description} -- could not find the expected text.")
            mismatches.append(description)

    print()
    print("Making QIDs in execute()'s printed output clickable:")

    if QID_LINK_HELPERS_MARKER in new_text:
        print("  [skipped]  linkify helpers already present.")
    elif API_CONST_LINE in new_text:
        new_text = new_text.replace(API_CONST_LINE, API_CONST_LINE + QID_LINK_HELPERS, 1)
        print("  [applied]  inserted RawHTML/linkify_qids helpers after the api const.")
    else:
        print("  [MISMATCH] could not find the api const line to insert helpers after.")
        mismatches.append("insert QID-linkify helpers")

    if FLUSH_HELPER_MARKER in new_text:
        print("  [skipped]  flush_captured_output() already present.")
    elif QID_LINK_HELPERS_MARKER in new_text:
        # Insert right after linkify_qids(), which the helpers above define.
        anchor = "    return escaped\nend\n"
        if anchor in new_text:
            new_text = new_text.replace(anchor, anchor + FLUSH_HELPER_BLOCK, 1)
            print("  [applied]  added flush_captured_output() for incremental display.")
        else:
            print("  [MISMATCH] could not find linkify_qids() to add flush_captured_output() after.")
            mismatches.append("insert flush_captured_output() helper")
    else:
        print("  [MISMATCH] could not find linkify_qids() to add flush_captured_output() after.")
        mismatches.append("insert flush_captured_output() helper")

    if EXECUTE_IMPL_RENAME_OLD in new_text:
        new_text = new_text.replace(EXECUTE_IMPL_RENAME_OLD, EXECUTE_IMPL_RENAME_NEW, 1)
        print("  [applied]  renamed execute()'s implementation to _execute_impl().")
    elif EXECUTE_IMPL_MARKER in new_text:
        print("  [skipped]  already renamed to _execute_impl().")
    else:
        print("  [MISMATCH] could not find execute()'s implementation to rename.")
        mismatches.append("rename execute() implementation to _execute_impl()")

    if EXECUTE_WRAPPER_MARKER in new_text:
        print("  [skipped]  execute() wrapper already present and up to date.")
    elif EXECUTE_IMPL_MARKER in new_text:
        new_text = new_text.replace(EXECUTE_IMPL_MARKER, EXECUTE_WRAPPER + EXECUTE_IMPL_MARKER, 1)
        print("  [applied]  added execute() wrapper that captures + linkifies output.")
    else:
        print("  [MISMATCH] could not find _execute_impl() to wrap.")
        mismatches.append("insert execute() wrapper")

    if NEW_RUN_BANNER in new_text:
        print("  [skipped]  Run section banner already clickable.")
    elif OLD_RUN_BANNER in new_text:
        new_text = new_text.replace(OLD_RUN_BANNER, NEW_RUN_BANNER, 1)
        print("  [applied]  made the Run section's 'Running execute(\"Q...\")' banner clickable.")
    else:
        print("  [MISMATCH] could not find the Run section's banner to update.")
        mismatches.append("make Run section banner clickable")

    if new_text == text:
        print()
        print(f"{target}: already fully up to date -- nothing to change.")
        if mismatches:
            print()
            print("Note: the following expected patterns weren't found, so they")
            print("were skipped rather than applied (the file may have been")
            print("hand-edited already). Double-check these by hand if unsure:")
            for description in mismatches:
                print(f"  - {description}")
        return

    backup = target.with_suffix(
        target.suffix + ".bak-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    )
    shutil.copy2(target, backup)
    print(f"Backed up original to: {backup}")

    target.write_text(new_text, encoding="utf-8")
    print(f"Wrote changes to {target}.")

    if mismatches:
        print()
        print("Warning: the following patches could NOT be applied automatically")
        print("(the file's existing content didn't match what was expected --")
        print("it may have already been hand-edited). Apply these by hand:")
        for description in mismatches:
            print(f"  - {description}")

    print(f"Done. {target} updated ({len(new_text.splitlines())} lines).")


if __name__ == "__main__":
    main()
