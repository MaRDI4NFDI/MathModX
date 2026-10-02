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

  6. The "## Run all computational tasks" section's task-discovery SPARQL
     query and each per-task execute(t.qid) call are wrapped in
     run_with_timeout() (60s / 180s respectively): a stuck HTTP request
     that never returns and never times out on its own used to hang the
     whole render forever, with no way to make progress. Now a timed-out
     call is logged and skipped instead, and the rest of the document
     still renders.

  7. get_computational_tasks_with_analytical_solutions() fetches its
     SPARQL query via curl in a separate OS process (curl_get_json_hard_
     timeout()) instead of HTTP.jl directly. A stalled DNS lookup or a
     TCP handshake a firewall silently drops can block Julia's single OS
     thread at a level run_with_timeout()'s @async + timedwait() can't
     preempt (the watchdog task needs that same frozen thread to fire).
     curl runs as its own process, so it can be force-killed after a
     hard deadline no matter what it's stuck on internally.

  8. flush_captured_output() no longer calls eof(pipe) to "pump" the
     redirect_stdout() pipe -- that blocks indefinitely whenever a flush
     call (one per solution) has nothing new to drain, which is exactly
     what happens for every solution after the first in a multi-solution
     task (their informational println()s are commented out). That was
     a genuine deadlock, and the real cause of the render hanging at the
     final "Run all computational tasks" chunk even with (6)/(7) in
     place. It's replaced with a bounded, non-blocking poll of
     bytesavailable().

  9. with_title_rows() now passes an explicit, generous size=(1800, 1300)
     to the figure it composes. Without it, Plots.default(dpi = 300)
     (set so savefig() exports at high resolution) also shrinks the
     *physical* canvas display()/show() computes GR's plot-area math
     against -- down to ~51mm x 34mm at Plots' default size=(600,400) --
     which a long axis/colorbar label can outgrow, driving GR's plot
     area to <= 0mm and crashing the render with `AssertionError:
     total_plotarea_horizontal > 0mm` when Quarto re-shows the captured
     plot (this only started showing up once (8) let multi-solution
     tasks' later plots actually get reached).

Usage:
    python3 update_analytical_solution_qmd.py [path/to/file.qmd]

A timestamped backup is written before any change. Safe to re-run.
"""

import sys
import shutil
import datetime
from pathlib import Path

DEFAULT_CANDIDATES = [
    "AnalyticalSolution.qmd",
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

function curl_get_json_hard_timeout(url::String, seconds::Real)
    out = IOBuffer()
    err = IOBuffer()
    curl_seconds = max(1, Int(round(seconds)))

    cmd = `curl -sS --connect-timeout $curl_seconds --max-time $curl_seconds $url`

    proc = try
        run(pipeline(cmd, stdout = out, stderr = err); wait = false)
    catch e
        return (:error, nothing, "could not start curl: $(e)")
    end

    deadline = time() + seconds + 5
    while process_running(proc) && time() < deadline
        sleep(0.25)
    end

    if process_running(proc)
        try
            kill(proc)
        catch
        end
        return (:timeout, nothing, nothing)
    end

    if proc.exitcode != 0
        return (:error, nothing, String(take!(err)))
    end

    body_str = String(take!(out))

    parsed = try
        JSON3.read(body_str)
    catch e
        return (:error, nothing, "could not parse curl's response as JSON: $(e)")
    end

    return (:ok, parsed, nothing)
end

function get_computational_tasks_with_analytical_solutions(
    query_api::String = query_api,
    query::String = computational_tasks_with_analytical_solutions_query;
    timeout_seconds::Real = 60
)
    url = query_api * "?query=" * HTTP.escapeuri(query) * "&format=json"

    status, body, err = curl_get_json_hard_timeout(url, timeout_seconds)

    if status == :timeout
        @error string(
            "SPARQL query to ", query_api, " timed out after ", timeout_seconds,
            "s -- curl got no response in time."
        )
        return NamedTuple[]
    elseif status == :error
        @error "SPARQL query failed" reason = err
        return NamedTuple[]
    end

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
include("../julia/Execute.jl")

function run_with_timeout(f, seconds::Real)
    ch = Channel{Tuple}(1)
    task = @async begin
        try
            put!(ch, (:ok, f(), nothing, nothing))
        catch err
            put!(ch, (:error, nothing, err, catch_backtrace()))
        end
    end
    outcome = timedwait(() -> istaskdone(task), seconds)
    outcome == :timed_out && return (:timeout, nothing, nothing, nothing)
    return take!(ch)
end

const DISCOVERY_TIMEOUT_SECONDS = 60
const TASK_TIMEOUT_SECONDS = 180

disc_status, disc_tasks, disc_err, disc_bt = run_with_timeout(
    () -> get_computational_tasks_with_analytical_solutions(),
    DISCOVERY_TIMEOUT_SECONDS
)

tasks = NamedTuple[]

if disc_status == :timeout
    msg = string(
        "get_computational_tasks_with_analytical_solutions() timed out after ",
        DISCOVERY_TIMEOUT_SECONDS, "s -- no tasks to run."
    )
    @error msg
    display(RawHTML(
        "<pre class=\"mathjax-process\" style=\"white-space: pre-wrap; font-family: inherit;\">" *
        linkify_qids(msg) *
        "</pre>"
    ))
elseif disc_status == :error
    @error "get_computational_tasks_with_analytical_solutions() failed" exception = (disc_err, disc_bt)
else
    tasks = disc_tasks
end

println("Found ", length(tasks), " computational task(s) with an analytical solution:")
for t in tasks
    println("- ", t.label, " (", t.qid, ")")
end
println()

for t in tasks
    banner = string(
        "=" ^ 70, "\n",
        "Running execute(\"", t.qid, "\")  -- ", t.label, "\n",
        "=" ^ 70,
    )
    display(RawHTML(
        "<pre style=\"white-space: pre-wrap; font-family: inherit;\">" *
        linkify_qids(banner) *
        "</pre>"
    ))

    status, _, err, bt = run_with_timeout(
        () -> (execute(t.qid; interactive = false); nothing),
        TASK_TIMEOUT_SECONDS
    )

    if status == :timeout
        msg = string(
            "execute(\"", t.qid, "\") timed out after ", TASK_TIMEOUT_SECONDS,
            "s -- skipping this task and moving on."
        )
        @error msg
        display(RawHTML(
            "<pre class=\"mathjax-process\" style=\"white-space: pre-wrap; font-family: inherit;\">" *
            linkify_qids(msg) *
            "</pre>"
        ))
    elseif status == :error
        @error "execute(\"$(t.qid)\") failed" exception = (err, bt)
    end
end
```
'''

# The document predates this whole hang-fixing effort with a SEPARATE,
# OLDER "## Run_All" section (header + its own {julia} chunk), which
# duplicates exactly what "## Run all computational tasks" (inserted
# above) now does properly -- except:
#   - its SPARQL fetch is a plain HTTP.get() with no timeout at all (the
#     exact class of bug NETWORK_HANG_FIX_PATCHES exists to fix, just in
#     a different function that was never touched);
#   - its per-task loop is a plain try/catch with no timeout either (the
#     exact class of bug HANG_FIX_PATCHES exists to fix);
#   - critically, "## Run_All" runs BEFORE "## evaluate_solution" later
#     in the document redefines evaluate_solution() with the
#     interactive::Bool kwarg -- so by the time INTERACTIVE_PATCHES'
#     "pass interactive = false" edit (applied to this chunk, since it's
#     the first/only unguarded "execute(t.qid)" call in the original
#     file) actually runs, evaluate_solution() is STILL bound to the
#     plain version `include("../julia/Execute.jl")` pulled in from
#     ../julia/evaluate_solution.jl (a separate file on disk this script
#     never touches), which doesn't accept that kwarg at all --
#     guaranteeing `MethodError(Core.kwcall, ...)` for every task it
#     processes. This is confirmed against a real render: it's the exact
#     error seen once the deadlock and GR-sizing fixes let rendering get
#     this far.
# The fix is simply to remove the old section outright -- every task
# still gets run exactly once, by the newer, properly-guarded section at
# the end of the document.
RUN_ALL_HEADER_MARKER = "## Run_All"

OLD_RUN_ALL_SECTION = r'''```

## Run_All

```{julia}
# =======================================================
# Find every computational task in MathModDB that has an
# analytical solution (via the MaRDI SPARQL query service),
# then run execute(...) for each one in turn.
#
# Note: execute() itself pauses with "Press [ENTER] to
# continue/finish" between plots, so running this still
# requires pressing Enter through each task's plots in turn.
# =======================================================


include("../julia/Execute.jl")

const SPARQL_ENDPOINT = "http://query.portal.mardi4nfdi.de/sparql"

const SPARQL_QUERY = """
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

# ------------------------------------------------------------
# Run the SPARQL query and return a Vector of
# (qid, label) for every distinct computational task found,
# in the order they first appear.
# ------------------------------------------------------------
function find_tasks_with_analytical_solutions(; endpoint::String = SPARQL_ENDPOINT)
    url = endpoint * "?query=" * HTTP.escapeuri(SPARQL_QUERY)

    response = HTTP.get(
        url;
        headers = ["Accept" => "application/sparql-results+json"]
    )
    body = JSON3.read(String(response.body))

    bindings = body[:results][:bindings]

    tasks = NamedTuple{(:qid, :label),Tuple{String,String}}[]
    seen = Set{String}()

    for b in bindings
        uri = String(b[:computational_task][:value])
        m = match(r"Q[0-9]+$", uri)
        m === nothing && continue
        qid = m.match

        qid in seen && continue
        push!(seen, qid)

        label = haskey(b, :computational_taskLabel) ?
            String(b[:computational_taskLabel][:value]) : qid

        push!(tasks, (qid = qid, label = label))
    end

    return tasks
end

# ------------------------------------------------------------
# Run execute(...) for every task found, continuing past
# individual failures.
# ------------------------------------------------------------
function run_all_analytical_solutions()
    tasks = find_tasks_with_analytical_solutions()

    if isempty(tasks)
        println("No computational tasks with an analytical solution were found.")
        return
    end

    println("Found ", length(tasks), " computational task(s) with an analytical solution:")
    for t in tasks
        println("  ", t.qid, ": ", t.label)
    end
    println()

    for (i, t) in enumerate(tasks)
        println(repeat("=", 60))
        println("Task $i/", length(tasks), ": ", t.label, " (", t.qid, ")")
        println(repeat("=", 60))
        try
            execute(t.qid; interactive = false); nothing
        catch err
            println("ERROR while running ", t.qid, ": ", err)
        end
        println()
    end
end

run_all_analytical_solutions()
nothing
```'''

NEW_RUN_ALL_SECTION = "```"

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
        "        constants,\n"
        "        inputs,\n"
        "        outputs,\n"
        "        solutions\n"
        "    )",
        "    evaluate_solution(\n"
        "        label,\n"
        "        qid,\n"
        "        parameters,\n"
        "        constants,\n"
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
        "    parameters::Vector{<:NamedTuple},\n"
        "    constants::Vector{<:NamedTuple},\n"
        "    inputs::Vector{<:NamedTuple},\n"
        "    outputs::Vector{<:NamedTuple},\n"
        "    solutions::Vector{<:NamedTuple}\n"
        ")",
        "function evaluate_solution(\n"
        "    task_label::String,\n"
        "    task_qid::String,\n"
        "    parameters::Vector{<:NamedTuple},\n"
        "    constants::Vector{<:NamedTuple},\n"
        "    inputs::Vector{<:NamedTuple},\n"
        "    outputs::Vector{<:NamedTuple},\n"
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
        # Deliberately anchored on the call's own text only, not on a fixed
        # indentation/context -- the HANG_FIX_PATCHES rewrite above moves
        # this same call inside a run_with_timeout(() -> ...) lambda with
        # different surrounding whitespace, so an already_marker anchored
        # to a specific leading-whitespace prefix would spuriously MISMATCH
        # once that other patch has run, even though this one's own change
        # (interactive = false) is already there, just nested differently.
        "Run section: pass interactive = false in the batch execute(t.qid) call",
        "        execute(t.qid)",
        "        execute(t.qid; interactive = false)",
        1,
        "execute(t.qid; interactive = false)",
    ),
    (
        "Run section: append '; nothing' to suppress execute(...)'s return value",
        "        execute(t.qid; interactive = false)\n",
        "        execute(t.qid; interactive = false); nothing\n",
        1,
        "execute(t.qid; interactive = false); nothing",
    ),
    (
        'Setup chunk: set ENV["GKSwstype"] = "100" before `using Plots`',
        # This anchor was wrong for a long time (assumed `using Symbolics` was
        # the Setup chunk's first import) -- the real chunk actually starts
        # with `using HTTP`, so this never once matched and silently fell
        # through to "could not find the expected text" on every run. That's
        # also the reason a GKS QtTerm window has been popping up during
        # render: GR was never actually told to run headless.
        "## Setup\n\n```{julia}\nusing HTTP\n",
        "## Setup\n\n```{julia}\n"
        'ENV["GKSwstype"] = "100"  # headless GR -- must be set before Plots/GR loads\n'
        "using HTTP\n",
        1,
        'ENV["GKSwstype"] = "100"',
    ),
]

# The defining formula is raw LaTeX (e.g. "A(\\Omega) \\equiv \\frac{D}{...}"),
# printed as plain text -- wrapping it in \(...\) tells MathJax to typeset
# it as math instead of showing the LaTeX source.
#
# That alone isn't enough: Quarto decides whether to load MathJax at all
# by scanning the document's static markdown source for math syntax
# BEFORE running any code, so math that only appears in a cell's printed
# output (like this) is invisible to that scan and MathJax never gets
# loaded, no matter how the output is formatted. The include-in-header
# block below forces it to load unconditionally, by loading it from a CDN
# directly instead of relying on Quarto's auto-detection.
FORMULA_PATCHES = [
    (
        "wrap the defining formula in \\(...\\) so MathJax renders it",
        '            println("  defining formula: ", sol.formula)',
        '            println("  defining formula: \\\\(", sol.formula, "\\\\)")',
        1,
    ),
    (
        "wrap each symbol name in \\(...\\) so MathJax renders it",
        '                println("    ", s.symbol, " -> ", represents_str)',
        '                println("    \\\\(", s.symbol, "\\\\)", " -> ", represents_str)',
        1,
    ),
]

# The Run section's original try/catch around execute(t.qid) had no time
# bound: if any HTTP call inside one task's execute() never returned (a
# stuck SPARQL response, a connection that never times out the way
# wikibase_helpers.jl's own readtimeout intends), the whole render hung
# forever on that one task with no way to make progress. Likewise the
# task-discovery SPARQL query itself, run once before this loop even
# starts, had no time bound at all. run_with_timeout() gives both an
# independent, hard deadline: if a call hasn't finished in time, give up
# on it and move on rather than blocking the whole document.
HANG_FIX_PATCHES = [
    (
        "wrap task discovery in a hard timeout",
        'include("../julia/Execute.jl")\n'
        "\n"
        "tasks = get_computational_tasks_with_analytical_solutions()",
        'include("../julia/Execute.jl")\n'
        "\n"
        "function run_with_timeout(f, seconds::Real)\n"
        "    ch = Channel{Tuple}(1)\n"
        "    task = @async begin\n"
        "        try\n"
        "            put!(ch, (:ok, f(), nothing, nothing))\n"
        "        catch err\n"
        "            put!(ch, (:error, nothing, err, catch_backtrace()))\n"
        "        end\n"
        "    end\n"
        "    outcome = timedwait(() -> istaskdone(task), seconds)\n"
        "    outcome == :timed_out && return (:timeout, nothing, nothing, nothing)\n"
        "    return take!(ch)\n"
        "end\n"
        "\n"
        "const DISCOVERY_TIMEOUT_SECONDS = 60\n"
        "const TASK_TIMEOUT_SECONDS = 180\n"
        "\n"
        "disc_status, disc_tasks, disc_err, disc_bt = run_with_timeout(\n"
        "    () -> get_computational_tasks_with_analytical_solutions(),\n"
        "    DISCOVERY_TIMEOUT_SECONDS\n"
        ")\n"
        "\n"
        "tasks = NamedTuple[]\n"
        "\n"
        "if disc_status == :timeout\n"
        "    msg = string(\n"
        '        "get_computational_tasks_with_analytical_solutions() timed out after ",\n'
        '        DISCOVERY_TIMEOUT_SECONDS, "s -- no tasks to run."\n'
        "    )\n"
        "    @error msg\n"
        "    display(RawHTML(\n"
        '        "<pre class=\\"mathjax-process\\" style=\\"white-space: pre-wrap; font-family: inherit;\\">" *\n'
        "        linkify_qids(msg) *\n"
        '        "</pre>"\n'
        "    ))\n"
        "elseif disc_status == :error\n"
        '    @error "get_computational_tasks_with_analytical_solutions() failed" exception = (disc_err, disc_bt)\n'
        "else\n"
        "    tasks = disc_tasks\n"
        "end",
        1,
        "const DISCOVERY_TIMEOUT_SECONDS",
    ),
    (
        "wrap each per-task execute() call in a hard timeout",
        "    try\n"
        "        execute(t.qid; interactive = false); nothing\n"
        "    catch err\n"
        '        @error "execute(\\"$(t.qid)\\") failed" exception = (err, catch_backtrace())\n'
        "    end",
        "    status, _, err, bt = run_with_timeout(\n"
        "        () -> (execute(t.qid; interactive = false); nothing),\n"
        "        TASK_TIMEOUT_SECONDS\n"
        "    )\n"
        "\n"
        "    if status == :timeout\n"
        "        msg = string(\n"
        '            "execute(\\"", t.qid, "\\") timed out after ", TASK_TIMEOUT_SECONDS,\n'
        '            "s -- skipping this task and moving on."\n'
        "        )\n"
        "        @error msg\n"
        "        display(RawHTML(\n"
        '            "<pre class=\\"mathjax-process\\" style=\\"white-space: pre-wrap; font-family: inherit;\\">" *\n'
        "            linkify_qids(msg) *\n"
        '            "</pre>"\n'
        "        ))\n"
        "    elseif status == :error\n"
        '        @error "execute(\\"$(t.qid)\\") failed" exception = (err, bt)\n'
        "    end",
        1,
        "status, _, err, bt = run_with_timeout(",
    ),
]

# run_with_timeout() above relies on Julia's cooperative scheduler getting
# a chance to check the deadline -- which requires whatever it's timing
# to periodically yield back to that scheduler. HTTP.jl calls normally do
# (they're built on the same async I/O Julia's own scheduler uses), but a
# few things don't: a DNS lookup that falls through to a blocking libc
# getaddrinfo() call, or a TCP handshake a firewall silently drops with no
# RST (so the OS-level connect() itself blocks). Either one can freeze the
# single OS thread the whole process runs on -- including the @async task
# that's supposed to be polling the deadline -- so run_with_timeout()
# never gets to fire at all. This was confirmed against the real hang:
# neither "Found N task(s)" nor the 60s timeout message ever appeared.
#
# The fix: run the discovery query's HTTP request as a genuinely separate
# OS process (curl), which can be force-killed after a hard deadline no
# matter what it's stuck on internally -- unlike an in-process Julia task,
# killing an OS process always works.
NETWORK_HANG_FIX_PATCHES = [
    (
        "make the task-discovery query resilient to a silently-dropped connection",
        "function get_computational_tasks_with_analytical_solutions(\n"
        "    query_api::String = query_api,\n"
        "    query::String = computational_tasks_with_analytical_solutions_query\n"
        ")\n"
        '    url = query_api * "?query=" * HTTP.escapeuri(query) * "&format=json"\n'
        "\n"
        "    body = http_get_json(url)\n"
        "\n"
        "    results  = get(body, :results, nothing)",
        "function curl_get_json_hard_timeout(url::String, seconds::Real)\n"
        "    out = IOBuffer()\n"
        "    err = IOBuffer()\n"
        "    curl_seconds = max(1, Int(round(seconds)))\n"
        "\n"
        "    cmd = `curl -sS --connect-timeout $curl_seconds --max-time $curl_seconds $url`\n"
        "\n"
        "    proc = try\n"
        "        run(pipeline(cmd, stdout = out, stderr = err); wait = false)\n"
        "    catch e\n"
        '        return (:error, nothing, "could not start curl: $(e)")\n'
        "    end\n"
        "\n"
        "    deadline = time() + seconds + 5\n"
        "    while process_running(proc) && time() < deadline\n"
        "        sleep(0.25)\n"
        "    end\n"
        "\n"
        "    if process_running(proc)\n"
        "        try\n"
        "            kill(proc)\n"
        "        catch\n"
        "        end\n"
        "        return (:timeout, nothing, nothing)\n"
        "    end\n"
        "\n"
        "    if proc.exitcode != 0\n"
        "        return (:error, nothing, String(take!(err)))\n"
        "    end\n"
        "\n"
        "    body_str = String(take!(out))\n"
        "\n"
        "    parsed = try\n"
        "        JSON3.read(body_str)\n"
        "    catch e\n"
        '        return (:error, nothing, "could not parse curl\'s response as JSON: $(e)")\n'
        "    end\n"
        "\n"
        "    return (:ok, parsed, nothing)\n"
        "end\n"
        "\n"
        "function get_computational_tasks_with_analytical_solutions(\n"
        "    query_api::String = query_api,\n"
        "    query::String = computational_tasks_with_analytical_solutions_query;\n"
        "    timeout_seconds::Real = 60\n"
        ")\n"
        '    url = query_api * "?query=" * HTTP.escapeuri(query) * "&format=json"\n'
        "\n"
        "    status, body, err = curl_get_json_hard_timeout(url, timeout_seconds)\n"
        "\n"
        "    if status == :timeout\n"
        "        @error string(\n"
        '            "SPARQL query to ", query_api, " timed out after ", timeout_seconds,\n'
        '            "s -- curl got no response in time. Check network/firewall ",\n'
        '            "reachability to that host (this timeout is enforced by a ",\n'
        '            "separate OS process, so it fires even when a pure-Julia guard ",\n'
        '            "would not)."\n'
        "        )\n"
        "        return NamedTuple[]\n"
        "    elseif status == :error\n"
        '        @error "SPARQL query failed" reason = err\n'
        "        return NamedTuple[]\n"
        "    end\n"
        "\n"
        "    results  = get(body, :results, nothing)",
        1,
        "curl_get_json_hard_timeout",
    ),
]

# flush_captured_output() calls eof(pipe) to "pump" the redirect_stdout()
# pipe so bytesavailable() reflects what was just written. But eof() on
# an open pipe with nothing currently buffered BLOCKS until either more
# data arrives or the pipe is closed -- and the pipe only closes once
# _execute_impl() returns, which can't happen while execution is stuck
# inside this very call. flush_captured_output() runs once per solution
# (right before each display(plt) in evaluate_solution.jl), and the
# per-solution informational println()s there are commented out -- so
# for any task with MORE THAN ONE solution, the second (and later) flush
# calls typically have nothing new to drain, and eof() blocks forever.
# This is a genuine deadlock, confirmed against the real hang: it
# explains exactly why every single-solution task worked (one flush
# call, always with real data queued) while both multi-solution tasks
# (3 solutions, 2 solutions) hung -- with the grid math, heatmap(), and
# savefig() all independently timed and confirmed fast in isolation.
OUTPUT_CAPTURE_HANG_FIX_PATCHES = [
    (
        "make flush_captured_output() non-blocking when there's nothing new to drain",
        "        flush(stdout)\n"
        "        eof(pipe)  # bytesavailable() alone never triggers a real read of\n"
        "                   # the pipe -- eof() does, and only blocks briefly here\n"
        "                   # since callers always print something first.\n"
        "        bytesavailable(pipe) == 0 && return\n"
        "        chunk = String(readavailable(pipe))",
        "        flush(stdout)\n"
        "        for _ in 1:3\n"
        "            bytesavailable(pipe) > 0 && break\n"
        "            sleep(0.02)\n"
        "        end\n"
        "        bytesavailable(pipe) == 0 && return\n"
        "        chunk = String(readavailable(pipe))",
        1,
        "for _ in 1:3",
    ),
]

# With the deadlock fixed, multi-solution tasks now actually reach their
# 2nd/3rd solution's display(plt) call for the first time -- and one of
# those plots crashes the render with:
#   AssertionError: total_plotarea_horizontal > 0mm
# raised from Plots' GR backend while Quarto itself re-shows a captured
# plot object (pdf/html/svg/png in turn -- hence "4 errors", one per
# format). This happens OUTSIDE any Julia-level try/catch we control
# (it's Quarto's own post-execution display step), so it can't be caught
# -- it has to be prevented. Root cause: Plots.default(dpi = 300) makes
# savefig() export at high resolution, but display()/show() size GR's
# physical plot area from the same `size` kwarg (in PIXELS) divided by
# that dpi. At Plots' default size=(600,400) and dpi=300, the physical
# canvas is only ~51mm x 34mm -- comfortably fit by short labels, but a
# long axis/colorbar title (as produced by axis_title(), which appends
# " : <symbol>") can need more margin than that canvas has width for,
# driving GR's computed plot area to <= 0mm. An explicit, generous pixel
# size on the final composed figure keeps the physical canvas well clear
# of that regardless of label length.
PLOT_SIZE_FIX_PATCHES = [
    (
        "with_title_rows(): give the composed figure an explicit, generous size",
        "function with_title_rows(plt, label_text::String, formula_text::String)\n"
        "    isempty(formula_text) && return plot(\n"
        "        blank_text_row(label_text, 9), plt,\n"
        "        layout = Plots.grid(2, 1, heights = [0.08, 0.92])\n"
        "    )\n"
        "\n"
        "    return plot(\n"
        "        blank_text_row(label_text, 9), blank_text_row(formula_text, 6), plt,\n"
        "        layout = Plots.grid(3, 1, heights = [0.08, 0.06, 0.86])\n"
        "    )\n"
        "end",
        "function with_title_rows(plt, label_text::String, formula_text::String)\n"
        "    isempty(formula_text) && return plot(\n"
        "        blank_text_row(label_text, 9), plt,\n"
        "        layout = Plots.grid(2, 1, heights = [0.08, 0.92]),\n"
        "        size = (1800, 1300)\n"
        "    )\n"
        "\n"
        "    return plot(\n"
        "        blank_text_row(label_text, 9), blank_text_row(formula_text, 6), plt,\n"
        "        layout = Plots.grid(3, 1, heights = [0.08, 0.06, 0.86]),\n"
        "        size = (1800, 1300)\n"
        "    )\n"
        "end",
        1,
        # Anchored on structure, not on the comment or the exact size value --
        # PLOT_SIZE_SHRINK_PATCHES below changes the numbers, and the comment
        # may since have been stripped, but this specific "heights..., size ="
        # shape only ever appears once this patch's own change is in place.
        "heights = [0.08, 0.92]),\n        size = (",
    ),
]

# size=(1800, 1300) above was deliberately generous to make absolutely sure
# the GR crash was gone -- confirmed, the render now gets past it. But at
# dpi=300 that's a genuinely large image (1800x1300 px, embedded near-native
# size in the HTML output), which is what "too big" refers to. The safe way
# to shrink it is to scale size AND dpi down by the SAME factor together:
# GR's margin math (the thing that was crashing) depends only on the
# physical canvas size = size_px / dpi, in mm -- halving both keeps that
# physical size, and therefore the exact same crash-safety margin, bit for
# bit identical, while halving the actual pixel dimensions that get
# embedded/displayed (and roughly quartering file size). Not a guess at a
# new, untested size -- the proven-safe canvas, just downsampled.
PLOT_SIZE_SHRINK_PATCHES = [
    (
        "halve the plot dpi (300 -> 150) alongside the figure size, to keep the same "
        "physical-mm safety margin while roughly halving the displayed/exported pixel size",
        "Plots.default(dpi = 300)  # export PNGs at a much higher resolution",
        "Plots.default(dpi = 150)",
        1,
        "Plots.default(dpi = 150)",
    ),
    (
        "with_title_rows(): halve the figure size (1800x1300 -> 900x650) to match the halved dpi",
        "size = (1800, 1300)",
        "size = (900, 650)",
        2,
        "size = (900, 650)",
    ),
]

# Every earlier fix above explained itself with a multi-paragraph comment
# written straight into the qmd -- useful while debugging, but it's the
# document's own code now, not a changelog, so it shouldn't carry the
# history of how it got fixed. These patches strip those comments back
# down to just the code (or a short, single line where one genuinely
# helps), leaving the actual fixes untouched.
COMMENT_CLEANUP_PATCHES = [
    (
        "strip the QID-linkify struct's explanatory comment",
        'const api = "https://portal.mardi4nfdi.de/w/api.php"\n'
        "\n"
        '# Every QID execute() prints -- "(Q123)" or a quoted "Q123" argument -- is\n'
        "# turned into a clickable link to that item's MaRDI portal page.\n"
        "\n"
        "struct RawHTML",
        'const api = "https://portal.mardi4nfdi.de/w/api.php"\n'
        "\n"
        "struct RawHTML",
        1,
    ),
    (
        "strip flush_captured_output()'s eof(pipe) explanatory comment",
        "        pipe === nothing && return\n"
        "        flush(stdout)\n"
        "        # eof(pipe) would block indefinitely if nothing new has been\n"
        "        # written yet (it waits for data or for the pipe to close, and\n"
        "        # the pipe can't close until this function returns) -- poll\n"
        "        # bytesavailable() directly instead, which never blocks.\n"
        "        for _ in 1:3\n",
        "        pipe === nothing && return\n"
        "        flush(stdout)\n"
        "        for _ in 1:3\n",
        1,
    ),
    (
        "strip with_title_rows()'s GR-crash explanatory comment",
        "function with_title_rows(plt, label_text::String, formula_text::String)\n"
        "    # Plots.default(dpi = 300) makes savefig() export at high resolution,\n"
        "    # but display()/show() size GR's physical plot area from this same\n"
        "    # `size` (in PIXELS) divided by that dpi -- at the default\n"
        "    # size=(600,400), that's only ~51mm x 34mm, which a long axis/colorbar\n"
        "    # label (axis_title() appends \" : <symbol>\") can need more margin than\n"
        "    # there is width for, driving GR's computed plot area to <= 0mm and\n"
        "    # raising `AssertionError: total_plotarea_horizontal > 0mm` when Quarto\n"
        "    # re-shows the captured plot. An explicit, generous pixel size keeps\n"
        "    # the physical canvas well clear of that regardless of label length.\n"
        "    isempty(formula_text) && return plot(\n",
        "function with_title_rows(plt, label_text::String, formula_text::String)\n"
        "    isempty(formula_text) && return plot(\n",
        1,
        # Requires the trailing "size = (" that only exists once
        # PLOT_SIZE_FIX_PATCHES has actually run, not just the bare function
        # signature -- which also matches the never-fixed, pristine original.
        "heights = [0.08, 0.92]),\n        size = (",
    ),
    (
        "strip Plots.default(dpi = 150)'s explanatory comment",
        "Plots.default(dpi = 150)  # export PNGs at a higher resolution (half of the\n"
        "# original 300 -- halved together with with_title_rows()'s figure `size` below,\n"
        "# so the physical canvas (size / dpi, in mm) GR computes margins against is\n"
        "# exactly unchanged, keeping the fix for \"total_plotarea_horizontal > 0mm\"\n"
        "# while roughly halving the actual pixel dimensions that get displayed/exported)",
        "Plots.default(dpi = 150)",
        1,
        "Plots.default(dpi = 150)\n\n\n",
    ),
    (
        "strip the 'Run all computational tasks' section's explanatory comments",
        "```{julia}\n"
        "# Defensive include: safe to re-run this chunk on its own (e.g. after a\n"
        "# kernel restart) even though execute() is already defined by \"## Execute\".\n"
        'include("../julia/Execute.jl")\n'
        "\n"
        "# ------------------------------------------------------------\n"
        "# Run a Julia call with a hard deadline: if it hasn't finished within\n"
        "# `seconds`, give up on it and move on instead of letting one stuck\n"
        "# HTTP call (e.g. a slow/stuck SPARQL query, or a task whose portal\n"
        "# lookups never come back) block the whole render forever.\n"
        "# ------------------------------------------------------------\n"
        "function run_with_timeout(f, seconds::Real)\n",
        "```{julia}\n"
        'include("../julia/Execute.jl")\n'
        "\n"
        "function run_with_timeout(f, seconds::Real)\n",
        1,
    ),
]

MATHJAX_MARKER = "MathJax-script"

OLD_HEADER_STYLE_BLOCK = (
    "        </style>\n"
    "engine: julia"
)
NEW_HEADER_STYLE_BLOCK = (
    "        </style>\n"
    "        <script id=\"MathJax-script\" async\n"
    '          src="https://cdnjs.cloudflare.com/ajax/libs/mathjax/3.2.2/es5/tex-mml-chtml.min.js">\n'
    "        </script>\n"
    "engine: julia"
)

# The include-in-header style block above sets `overflow: visible !important`
# on the cell-output containers, so a wide plot image is no longer clipped or
# given its own scrollbar by that container -- it just overflows, forcing a
# horizontal scrollbar on the WHOLE page instead of shrinking to fit. Quarto's
# own default CSS normally keeps images responsive (max-width: 100%), but it's
# safest to say so explicitly here rather than rely on that not being
# overridden elsewhere. height: auto keeps the aspect ratio when width shrinks.
RESPONSIVE_IMG_MARKER = "img {\n            max-width: 100% !important;"

OLD_CELL_OUTPUT_STYLE_RULE = (
    "          .cell-output, .cell-output-display, .output_area, .jp-OutputArea-output {\n"
    "            max-height: none !important;\n"
    "            overflow: visible !important;\n"
    "          }\n"
)
NEW_CELL_OUTPUT_STYLE_RULE = (
    "          .cell-output, .cell-output-display, .output_area, .jp-OutputArea-output {\n"
    "            max-height: none !important;\n"
    "            overflow: visible !important;\n"
    "          }\n"
    "          img {\n"
    "            max-width: 100% !important;\n"
    "            height: auto !important;\n"
    "          }\n"
)

# MathJax's default config never looks for math inside <pre>/<code> (or
# script/style/textarea) tags -- and flush_captured_output() below wraps
# every captured line, including the formula, in exactly that kind of
# <pre>. processHtmlClass opts specific elements back in without touching
# the default skip behavior for the echoed-source-code <pre> blocks
# Quarto also emits (those still must stay untouched, raw text).
MATHJAX_CONFIG_MARKER = "processHtmlClass"

OLD_MATHJAX_SCRIPT_TAG = (
    "        <script id=\"MathJax-script\" async\n"
    '          src="https://cdnjs.cloudflare.com/ajax/libs/mathjax/3.2.2/es5/tex-mml-chtml.min.js">\n'
    "        </script>\n"
)
NEW_MATHJAX_SCRIPT_TAG = (
    "        <script>\n"
    "          window.MathJax = { options: { processHtmlClass: 'mathjax-process' } };\n"
    "        </script>\n"
    "        <script id=\"MathJax-script\" async\n"
    '          src="https://cdnjs.cloudflare.com/ajax/libs/mathjax/3.2.2/es5/tex-mml-chtml.min.js">\n'
    "        </script>\n"
)

QID_LINK_HELPERS_MARKER = "struct RawHTML"

API_CONST_LINE = 'const api = "https://portal.mardi4nfdi.de/w/api.php"'

QID_LINK_HELPERS = r'''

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
        for _ in 1:3
            bytesavailable(pipe) > 0 && break
            sleep(0.02)
        end
        bytesavailable(pipe) == 0 && return
        chunk = String(readavailable(pipe))
        isempty(chunk) && return
        display(RawHTML(
            "<pre class=\"mathjax-process\" style=\"white-space: pre-wrap; font-family: inherit;\">" *
            linkify_qids(chunk) *
            "</pre>"
        ))
    catch
        # best-effort only -- never abort the task currently running
    end
end
'''

# For a real file where flush_captured_output() already exists (so the
# marker-gated insert above is skipped), the pre tag it already has needs
# the same class added on its own.
OLD_FLUSH_PRE_TAG = r'''            "<pre style=\"white-space: pre-wrap; font-family: inherit;\">" *
            linkify_qids(chunk) *'''
NEW_FLUSH_PRE_TAG = r'''            "<pre class=\"mathjax-process\" style=\"white-space: pre-wrap; font-family: inherit;\">" *
            linkify_qids(chunk) *'''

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
#
# Deliberately anchored on the banner's own content only, NOT on whatever
# comes right after it (that used to always be a literal "    try", but
# the HANG_FIX_PATCHES rewrite above replaces that try/catch with a
# run_with_timeout() call -- anchoring on "    try" here would make this
# check spuriously report a mismatch once that other patch has run, even
# though the banner itself is untouched and already correct).
OLD_RUN_BANNER = (
    "for t in tasks\n"
    '    println("=" ^ 70)\n'
    '    println("Running execute(\\"", t.qid, "\\")  -- ", t.label)\n'
    '    println("=" ^ 70)'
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
    "    ))"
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
        "error: could not find AnalyticalSolution.qmd, AnalyticalSolution_2.qmd, "
        "or Analytical_Solution_2.qmd in the current directory.\n"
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
    print("Removing the old, pre-fix '## Run_All' section (duplicates '## Run all computational tasks',")
    print("and guaranteed to MethodError now that interactive=false is threaded through):")

    if RUN_ALL_HEADER_MARKER not in new_text:
        print("  [skipped]  '## Run_All' section already absent.")
    elif OLD_RUN_ALL_SECTION in new_text:
        new_text = new_text.replace(OLD_RUN_ALL_SECTION, NEW_RUN_ALL_SECTION, 1)
        print("  [applied]  removed the old '## Run_All' section.")
    else:
        print(
            "  [MISMATCH] found a '## Run_All' header but its content didn't match the "
            "expected block -- left in place. Remove it by hand: everything from the 'end' "
            "that closes execute() through the next '## evaluate_solution' header."
        )
        mismatches.append("remove old '## Run_All' section")

    print()
    print("Loading MathJax (Quarto doesn't detect math generated at runtime):")

    if MATHJAX_MARKER in new_text:
        print("  [skipped]  MathJax script tag already present.")
    elif OLD_HEADER_STYLE_BLOCK in new_text:
        new_text = new_text.replace(OLD_HEADER_STYLE_BLOCK, NEW_HEADER_STYLE_BLOCK, 1)
        print("  [applied]  added a MathJax <script> tag to include-in-header.")
    else:
        print("  [MISMATCH] could not find the include-in-header style block to add MathJax after.")
        mismatches.append("load MathJax unconditionally")

    # NEW_MATHJAX_SCRIPT_TAG contains OLD_MATHJAX_SCRIPT_TAG as a substring
    # (the config script is prepended, not replacing anything), so apply_patch's
    # usual "check old first" order would re-match and re-apply this forever.
    # Check the marker first instead, same as the MATHJAX_MARKER check above.
    if MATHJAX_CONFIG_MARKER in new_text:
        print("  [skipped]  MathJax processHtmlClass config already present.")
    elif OLD_MATHJAX_SCRIPT_TAG in new_text:
        new_text = new_text.replace(OLD_MATHJAX_SCRIPT_TAG, NEW_MATHJAX_SCRIPT_TAG, 1)
        print("  [applied]  configure MathJax to process math inside our <pre> output blocks")
    else:
        print("  [MISMATCH] could not find the MathJax script tag to add config before.")
        mismatches.append("MathJax processHtmlClass config")

    print()
    print("Making plot images shrink to fit the page instead of forcing horizontal scroll:")

    if RESPONSIVE_IMG_MARKER in new_text:
        print("  [skipped]  responsive img CSS rule already present.")
    elif OLD_CELL_OUTPUT_STYLE_RULE in new_text:
        new_text = new_text.replace(OLD_CELL_OUTPUT_STYLE_RULE, NEW_CELL_OUTPUT_STYLE_RULE, 1)
        print("  [applied]  added an img { max-width: 100% } CSS rule to include-in-header.")
    else:
        print("  [MISMATCH] could not find the cell-output style rule to add the img rule after.")
        mismatches.append("add responsive img CSS rule")

    print()
    print("Rendering the formula and symbol names as math (MathJax):")

    for patch_spec in FORMULA_PATCHES:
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
    print("Guarding the batch loop against a stuck HTTP call:")

    for patch_spec in HANG_FIX_PATCHES:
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
    print("Making the task-discovery query resilient to a silently-dropped connection:")

    for patch_spec in NETWORK_HANG_FIX_PATCHES:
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

    for patch_spec in OUTPUT_CAPTURE_HANG_FIX_PATCHES:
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
    print("Fixing GR's \"total_plotarea_horizontal > 0mm\" crash on long axis/colorbar labels:")

    for patch_spec in PLOT_SIZE_FIX_PATCHES:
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
    print("Shrinking plot output size (keeping the same crash-safety margin):")

    for patch_spec in PLOT_SIZE_SHRINK_PATCHES:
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

    new_text, status = apply_patch(
        new_text,
        "mark captured-output <pre> blocks for MathJax processing",
        OLD_FLUSH_PRE_TAG,
        NEW_FLUSH_PRE_TAG,
        1,
    )
    if status == "applied":
        print("  [applied]  mark captured-output <pre> blocks for MathJax processing.")
    elif status == "already":
        print("  [skipped]  captured-output <pre> already marked for MathJax.")
    else:
        print("  [MISMATCH] could not find the captured-output <pre> tag to mark.")
        mismatches.append("mark captured-output <pre> for MathJax")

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

    print()
    print("Cleaning up explanatory comments (keeping the code, dropping the backstory):")

    for patch_spec in COMMENT_CLEANUP_PATCHES:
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
