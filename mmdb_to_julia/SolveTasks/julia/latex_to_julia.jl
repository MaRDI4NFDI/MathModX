# ------------------------------------------------------------------
# A minimal LaTeX -> Julia-syntax translator for simple
# constructs (fractions, superscripts/subscripts, trig, sqrt).
# This is intentionally narrow -- general LaTeX parsing is a much
# bigger project
# ------------------------------------------------------------------

# LaTeX command name => the Julia identifier character it becomes.
# (Returned by a function rather than stored in a `const`, so that
# re-including this file in a running session never triggers a
# constant-redefinition warning.)
function latex_letters()
    return [
        "alpha" => "\u03b1",   # α
        "beta" => "\u03b2",   # β
        "gamma" => "\u03b3",   # γ
        "delta" => "\u03b4",   # δ
        "epsilon" => "\u03b5",   # ε
        "varepsilon" => "\u03f5",   # ϵ
        "zeta" => "\u03b6",   # ζ
        "eta" => "\u03b7",   # η
        "theta" => "\u03b8",   # θ
        "vartheta" => "\u03d1",   # ϑ
        "iota" => "\u03b9",   # ι
        "kappa" => "\u03ba",   # κ
        "lambda" => "\u03bb",   # λ
        "mu" => "\u03bc",   # μ
        "nu" => "\u03bd",   # ν
        "xi" => "\u03be",   # ξ
        "pi" => "\u03c0",   # π
        "rho" => "\u03c1",   # ρ
        "varrho" => "\u03f1",   # ϱ
        "sigma" => "\u03c3",   # σ
        "varsigma" => "\u03c2",   # ς
        "tau" => "\u03c4",   # τ
        "upsilon" => "\u03c5",   # υ
        "phi" => "\u03c6",   # φ
        "varphi" => "\u03d5",   # ϕ
        "chi" => "\u03c7",   # χ
        "psi" => "\u03c8",   # ψ
        "omega" => "\u03c9",   # ω
        "Gamma" => "\u0393",   # Γ
        "Delta" => "\u0394",   # Δ
        "Theta" => "\u0398",   # Θ
        "Lambda" => "\u039b",   # Λ
        "Xi" => "\u039e",   # Ξ
        "Pi" => "\u03a0",   # Π
        "Sigma" => "\u03a3",   # Σ
        "Upsilon" => "\u03a5",   # Υ
        "Phi" => "\u03a6",   # Φ
        "Psi" => "\u03a8",   # Ψ
        "Omega" => "\u03a9",   # Ω
        "ell" => "\u2113",   # ℓ
    ]
end

# Index of the "}" matching the "{" at index i of s, or nothing.
function matching_brace(s::String, i::Int)
    depth = 0
    for j in i:lastindex(s)
        isvalid(s, j) || continue
        c = s[j]
        if c == '{'
            depth += 1
        elseif c == '}'
            depth -= 1
            depth == 0 && return j
        end
    end
    return nothing
end

# Read a "{...}" group starting at or after index `pos` (skipping
# spaces). Returns (content, index_after_group), or nothing if there
# is no balanced group there.
function read_group(s::String, pos::Int)
    p = pos
    while p <= lastindex(s) && isspace(s[p])
        p = nextind(s, p)
    end
    (p <= lastindex(s) && s[p] == '{') || return nothing
    close = matching_brace(s, p)
    close === nothing && return nothing
    return (s[nextind(s, p):prevind(s, close)], nextind(s, close))
end

# \frac{num}{den} -> ((num)/(den)), with arbitrary nesting inside the
# braces. The LAST \frac in the string never contains another \frac in
# its arguments, so converting from the back handles nesting without
# recursion. A malformed fraction is left as it is. The whole fraction is
# wrapped in parentheses, so that a neighbouring factor (as in
# "\frac{1}{2}gt^2") multiplies the entire fraction instead of binding to
# its denominator.
function convert_fractions(s::String)
    while true
        r = findlast("\\frac", s)
        r === nothing && return s
        num = read_group(s, nextind(s, last(r)))
        num === nothing && return s
        den = read_group(s, num[2])
        den === nothing && return s
        s = string(
            s[1:prevind(s, first(r))],
            "((", num[1], ")/(", den[1], "))",
            s[den[2]:end]
        )
    end
end

# Vertical bars -> abs(...). Directional forms (\left| ... \right|,
# \lvert ... \rvert) are unambiguous and may be nested. Plain "|" bars
# carry no direction, so they are paired in order of appearance (1st
# opens, 2nd closes, ...), which handles |x| but not nested plain bars.
function convert_abs_bars(s::String)
    s = replace(s, r"\\left\s*\|" => "\u0001")
    s = replace(s, r"\\right\s*\|" => "\u0002")
    s = replace(s, r"\\lvert(?![A-Za-z])" => "\u0001")
    s = replace(s, r"\\rvert(?![A-Za-z])" => "\u0002")

    io = IOBuffer()
    open_bar = false
    for c in s
        if c == '|'
            print(io, open_bar ? ")" : "abs(")
            open_bar = !open_bar
        elseif c == '\u0001'
            print(io, "abs(")
        elseif c == '\u0002'
            print(io, ")")
        else
            print(io, c)
        end
    end
    return String(take!(io))
end

# Standard function names as they look after the conversion above.
function function_names_regex()
    return "(?:asin|acos|atan|sinh|cosh|tanh|sqrt|exp|log|sin|cos|tan)"
end

# f1f2(...) -> f1(f2(...)) for directly adjacent function names, e.g. "logcosh(x)"
# from \ln\cosh(x). Chains of any length are handled.
function nest_function_chains(s::String)
    f = function_names_regex()
    pattern = Regex("(?<![\\p{L}_])(" * f * ")(" * f * ")\\(")
    while true
        m = match(pattern, s)
        m === nothing && return s
        open_idx = m.offset + ncodeunits(m.match) - 1          # index of the "("
        close_idx = matching_paren(s, open_idx)
        close_idx === nothing && return s                        # unbalanced: leave it
        s = string(
            s[1:prevind(s, m.offset)],
            m.captures[1], "(", m.captures[2], s[open_idx:close_idx], ")",
            s[nextind(s, close_idx):end]
        )
    end
end

# Index of the ")" matching the "(" at index i of s, or nothing.
function matching_paren(s::String, i::Int)
    depth = 0
    for j in i:lastindex(s)
        isvalid(s, j) || continue
        c = s[j]
        if c == '('
            depth += 1
        elseif c == ')'
            depth -= 1
            depth == 0 && return j
        end
    end
    return nothing
end

# Subscript groups made of letters, digits and (nested) subscripts only become
# plain identifier parts: k_{2} -> k_2, c_{S_0} -> c_S_0, c_{S_{0}} -> c_S_0,
# k_{-1} -> k_m1.
# Other groups (e.g. x_{i+1}) are left alone.
function flatten_subscripts(s::String)
    out = IOBuffer()
    i = firstindex(s)
    while i <= lastindex(s)
        if s[i] == '_' && nextind(s, i) <= lastindex(s) && s[nextind(s, i)] == '{'
            j = nextind(s, i)
            close = matching_brace(s, j)
            if close !== nothing
                inner = s[nextind(s, j):prevind(s, close)]
                plain = replace(inner, r"[{}]" => "")
                # a leading minus sign becomes "m": k_{-1} -> k_m1
                if occursin(r"^-?[\p{L}\d_]+$", plain) && !startswith(plain, "_")
                    print(out, "_", startswith(plain, "-") ? "m" * plain[2:end] : plain)
                    i = nextind(s, close)
                    continue
                end
            end
        end
        print(out, s[i])
        i = nextind(s, i)
    end
    return String(take!(out))
end

# Split an equation at its first "=" outside of parentheses and braces, so that
# an argument like c_S(t=0) on the left-hand side is not cut: returns
# (lhs, rhs), or nothing if there is no such "=".
function split_equation(s::AbstractString)
    depth = 0
    for (k, c) in pairs(String(s))
        if c in ('(', '{', '[')
            depth += 1
        elseif c in (')', '}', ']')
            depth -= 1
        elseif c == '=' && depth == 0
            str = String(s)
            return (str[1:prevind(str, k)], str[nextind(str, k):end])
        end
    end
    return nothing
end

# strict = true (used for whole formulas, not for symbol names): stop if an
# unsupported LaTeX command is left over.
function latex_to_julia(tex::String; verbose::Bool=true, strict::Bool=false)
    s = tex

    # Fractions
    s = replace(s, r"\\[dt]frac" => "\\frac")
    s = convert_fractions(s)

    # Greek letters and \ell. This must come BEFORE any rule that strips
    # the backslash of a following command (e.g. "\pi\sqrt" must not
    # turn into "\pisqrt" first).
    for (name, letter) in latex_letters()
        s = replace(s, Regex("\\\\" * name * "(?![A-Za-z])") => letter)
    end

    # \infty: as (part of) a subscript it becomes the name "inf", so that
    # v_\infty and v_{\infty} both give the identifier v_inf; on its own it
    # is Julia's Inf.
    s = replace(s, r"_\{\s*\\infty\s*\}" => "_inf")
    s = replace(s, r"_\\infty(?![A-Za-z])" => "_inf")
    s = replace(s, r"\\infty(?![A-Za-z])" => "Inf")

    # Square root (its braces become parentheses below)
    s = replace(s, r"\\sqrt" => "sqrt")

    # Left and right brackets
    s = replace(s, "\\left(" => "(")
    s = replace(s, "\\right)" => ")")

    # Absolute value bars: |x|, \left| x \right|, \lvert x \rvert -> abs(x)
    s = convert_abs_bars(s)

    # Relational operators (for inequalities such as constraints).
    # The lookahead keeps e.g. "\le" from matching inside "\left" or
    # "\leftarrow", and "\geq" before "\ge" is not an issue since both
    # map to ">=".
    s = replace(s, r"\\(?:geq|ge)(?![A-Za-z])" => ">=")
    s = replace(s, r"\\(?:leq|le)(?![A-Za-z])" => "<=")
    s = replace(s, r"\\gt(?![A-Za-z])" => ">")
    s = replace(s, r"\\lt(?![A-Za-z])" => "<")
    # Definitions of quantities use "\equiv" instead of "=" (the two sides are
    # the same thing by definition); it is treated like "=".
    s = replace(s, r"\\equiv(?![A-Za-z])" => "=")
    s = replace(s, "\u2261" => "=")   # ≡
    s = replace(s, "\u2265" => ">=")   # ≥
    s = replace(s, "\u2264" => "<=")   # ≤

    # Add a multiplication sign * between two parenthesized groups
    s = replace(s, r"\)\s*\(" => ")*(")

    # Standard functions: \exp, \sin, \cos, ... become Julia function names.
    # (Without this a leftover "\" would be read by Julia as the
    # left-division operator, and "(a)\exp(b)" would silently become b/a.)
    for (name, julia_name) in (
        "exp" => "exp", "ln" => "log", "log" => "log",
        "sin" => "sin", "cos" => "cos", "tan" => "tan",
        "sinh" => "sinh", "cosh" => "cosh", "tanh" => "tanh",
        "arcsin" => "asin", "arccos" => "acos", "arctan" => "atan"
    )
        s = replace(s, Regex("\\\\" * name * "(?![A-Za-z])") => julia_name)
    end

    # Multiplication signs and LaTeX spacing commands
    s = replace(s, r"\\(?:cdot|times)(?![A-Za-z])" => "*")
    s = replace(s, r"\\[,;:!]" => "")
    s = replace(s, r"\\quad(?![A-Za-z])" => "")

    # A symbol, number or closing brace followed by a SPACE and an opening
    # parenthesis is a product in LaTeX, e.g. "k_2 q_e (q_e - q_0) t": insert
    # the "*" (otherwise, after the spaces are removed, Julia would read
    # "q_e(q_e-q_0)" as a call of q_e). Function names (exp, sin, ...) are
    # excluded: "\exp (x)" stays a call.
    s = replace(s, r"([\p{L}\d}])(?<!exp)(?<!log)(?<!sin)(?<!cos)(?<!tan)(?<!sinh)(?<!cosh)(?<!tanh)(?<!asin)(?<!acos)(?<!atan)(?<!sqrt)(?<!abs)\s+\(" => s"\1*(")

    # Subscripts with a simple braced name: k_{2} -> k_2, \sigma_{rr} -> \u03c3_rr
    # (an identifier). Otherwise the braces would become parentheses and
    # Julia would read "k_(2)" as a call of a function k_. A subscript that
    # itself has a subscript is flattened the same way: c_{S_0} and c_{S_{0}}
    # -> c_S_0 (see flatten_subscripts).
    s = flatten_subscripts(s)

    # Remove remaining backslash-commands' braces, stray spaces
    s = replace(s, "{" => "(")
    s = replace(s, "}" => ")")
    s = replace(s, r"\s+" => "")

    # A closing parenthesis directly followed by a letter or digit means a
    # product, e.g. "(1)/(2)g": insert the missing "*" (Julia would otherwise
    # read "(2)g" as a coefficient binding tighter than the division).
    s = replace(s, r"\)(?=[\p{L}\d])" => ")*")

    # A function written directly in front of another one, e.g. \ln\cosh(x),
    # means ln(cosh(x)): add the missing parentheses.
    s = nest_function_chains(s)

    # Exponent digits directly followed by a letter, e.g. "k^2W": in
    # LaTeX that means k^2 * W, but Julia reads "2W" as a coefficient
    # and would parse k^(2W). Insert the missing "*".
    s = replace(s, r"\^(\d+)(?=\p{L})" => s"^\1*")

    # A backslash that is still left is a LaTeX command that is not supported
    # (and Julia would read it as the division operator): stop with a clear message.
    if strict && occursin('\\', s)
        cmds = unique([m.match for m in eachmatch(r"\\[A-Za-z]*", s)])
        error("Unsupported LaTeX command(s) in formula \"", tex, "\": ", join(cmds, ", "))
    end

    verbose && println("  Converted from LaTeX to Julia: ", s)

    return s
end
