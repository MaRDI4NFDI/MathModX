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

function run_all_computational_tasks(;
    discovery_timeout_seconds::Real = 60,
    task_timeout_seconds::Real = 180,
)
    disc_status, disc_tasks, disc_err, disc_bt = run_with_timeout(
        () -> get_computational_tasks_with_analytical_solutions(),
        discovery_timeout_seconds
    )

    tasks = NamedTuple[]

    if disc_status == :timeout
        msg = string(
            "get_computational_tasks_with_analytical_solutions() timed out after ",
            discovery_timeout_seconds, "s -- no tasks to run."
        )
        @error msg
        display(html_pre(msg))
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
        display(html_pre(banner))

        status, _, err, bt = run_with_timeout(
            () -> (execute(t.qid; interactive = false); nothing),
            task_timeout_seconds
        )

        if status == :timeout
            msg = string(
                "execute(\"", t.qid, "\") timed out after ", task_timeout_seconds,
                "s -- skipping this task and moving on."
            )
            @error msg
            display(html_pre(msg))
        elseif status == :error
            @error "execute(\"$(t.qid)\") failed" exception = (err, bt)
        end
    end

    return nothing
end

run_all_computational_tasks()
