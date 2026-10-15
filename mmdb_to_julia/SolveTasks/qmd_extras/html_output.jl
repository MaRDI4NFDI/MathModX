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

function html_pre(text::String)
    return RawHTML(
        "<pre class=\"mathjax-process\" style=\"white-space: pre-wrap; font-family: inherit;\">" *
        linkify_qids(text) *
        "</pre>"
    )
end

const _CAPTURE_PIPE = Ref{Any}(nothing)

# Shows whatever has been printed so far inside a capturing execute() call.
# Does nothing when output is not being captured.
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
        display(html_pre(chunk))
    catch
        # best-effort only -- never abort the task currently running
    end
end

# Runs f() with stdout captured and shown as HTML with clickable QIDs.
function with_captured_output(f)
    old_stdout = stdout
    rd, wr = redirect_stdout()
    _CAPTURE_PIPE[] = rd
    try
        return f()
    finally
        flush(wr)
        redirect_stdout(old_stdout)
        close(wr)
        flush_captured_output()
        _CAPTURE_PIPE[] = nothing
    end
end
