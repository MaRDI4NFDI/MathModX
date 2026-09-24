#!/usr/bin/env python3
"""
update_analytical_solution_qmd.py

Patches AnalyticalSolution_2.qmd (or Analytical_Solution_2.qmd) to add:

  1. A new "## get_computational_tasks" section, defining
     get_computational_tasks_with_analytical_solutions() -- runs the SPARQL
     query against https://query.portal.mardi4nfdi.de/sparql and returns the
     distinct list of computational tasks that have at least one analytical
     solution. Inserted right before the "## latex_to_function" section
     (i.e. right after "## get_solutions").

  2. A new "## Run all computational tasks" section, appended at the very
     end of the file, which calls execute(qid; interactive = false) for
     every task returned by that query (each call wrapped in try/catch so
     one failing task doesn't abort the batch).

  3. An "interactive::Bool = true" keyword argument threaded through the
     pre-existing "execute" and "evaluate_solution" functions, so that a
     single manual call like execute("Q6821156") still pauses between
     plots with "Press [ENTER] to continue" exactly as before, while the
     batch loop in section 2 (which passes interactive = false) runs
     straight through all tasks without blocking on readline().

Usage:
    python3 update_analytical_solution_qmd.py [path/to/file.qmd]

If no path is given, it looks for "AnalyticalSolution_2.qmd" and then
"Analytical_Solution_2.qmd" in the current directory.

A timestamped backup (<file>.bak-YYYYmmdd-HHMMSS) is written before any
change. Re-running the script on an already-patched file is a no-op.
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

# ============================================================================
# Run the SPARQL query above against the MaRDI query service and return the
# distinct list of computational tasks that have at least one analytical
# solution, as (qid, label) pairs -- deduplicated, since a task with several
# analytical solutions would otherwise appear once per solution.
# ============================================================================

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
# =========================================================
# Run execute() for every computational task in the MaRDI
# knowledge graph that has at least one analytical solution
# =========================================================
# Defensive include: execute() is already defined by the "## Execute"
# chunk earlier in this document during a normal top-to-bottom render,
# but re-including it here makes this chunk safe to re-run on its own
# too (e.g. after a kernel restart), since Julia just warns on and
# then accepts a redefinition of the same method.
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

# ============================================================================
# Patches to the two PRE-EXISTING sections ("## Execute" and
# "## evaluate_solution"), threading an `interactive::Bool = true` keyword
# argument through both functions so the batch loop above can opt out of
# the per-plot "Press [ENTER] to continue" / readline() pause by passing
# interactive = false, while a manual execute("Q...") call keeps pausing
# between plots exactly as before (interactive defaults to true).
#
# Each entry is (description, old_text, new_text, count). `count` is the
# exact number of occurrences `old_text` is expected to have (str.replace
# is only given that count, so a mismatch -- e.g. 1 expected but 2 found --
# still only touches `count` of them; see the idempotency/verification
# logic in apply_patch below for how mismatches are reported).
# ============================================================================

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
        "evaluate_solution(): guard gui()/readline() with `if interactive` (1D and 2D branches)",
        "            display(plt)\n"
        "            gui()\n"
        "            println(prompt)\n"
        "            readline()",
        "            display(plt)\n"
        "            if interactive\n"
        "                gui()\n"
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
        "Run section: append '; nothing' to the execute(...) call to suppress its return value",
        "        execute(t.qid; interactive = false)\n",
        "        execute(t.qid; interactive = false); nothing\n",
        1,
    ),
]


def apply_patch(text, description, old, new, expected_count):
    """
    Apply one (old -> new) patch to `text`.

    Returns (new_text, status) where status is one of:
      "applied"    -- old was found (expected_count times) and replaced
      "already"    -- new is already present -- nothing to do
      "mismatch"   -- neither old nor new found as expected -- text unchanged
    """
    if text.count(new) >= expected_count:
        return text, "already"

    found = text.count(old)

    if found == 0:
        return text, "mismatch"

    # Replace up to expected_count occurrences, left to right.
    patched = text.replace(old, new, expected_count)
    return patched, "applied"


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

    # Note: even if both sections are already present (e.g. this file was
    # patched by an older version of this script), we still fall through to
    # apply the INTERACTIVE_PATCHES below -- an older run may have inserted
    # the sections without the interactive::Bool threading, or without
    # interactive = false in the batch call, and re-running should still fix
    # those. Only truly nothing left to do (all patches already applied) is
    # detected and reported at the very end.

    if INSERT_BEFORE_MARKER not in text and not already_has_tasks:
        sys.exit(
            f"error: could not find the marker '{INSERT_BEFORE_MARKER}' in {target}.\n"
            "The file structure may have changed -- insert the "
            "'## get_computational_tasks' section manually."
        )

    new_text = text

    if not already_has_tasks:
        new_text = new_text.replace(
            INSERT_BEFORE_MARKER,
            GET_COMPUTATIONAL_TASKS_SECTION + INSERT_BEFORE_MARKER,
            1,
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
    mismatches = []

    for description, old, new, expected_count in INTERACTIVE_PATCHES:
        new_text, status = apply_patch(new_text, description, old, new, expected_count)

        if status == "applied":
            print(f"  [applied]  {description}")
        elif status == "already":
            print(f"  [skipped]  {description} (already present)")
        else:
            print(f"  [MISMATCH] {description} -- could not find the expected text.")
            mismatches.append(description)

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