# ------------------------------------------------------------------
# A minimal LaTeX -> Julia-syntax translator for this formula's
# constructs (fractions, superscripts/subscripts, trig, sqrt).
# This is intentionally narrow -- general LaTeX parsing is a much
# bigger project -- but covers what Kirsch-style formulas need.
# ------------------------------------------------------------------

const GREEK_LETTERS = Dict(
    "alpha" => "α", "beta" => "β", "gamma" => "γ", "delta" => "δ",
    "epsilon" => "ε", "varepsilon" => "ϵ", "zeta" => "ζ", "eta" => "η",
    "theta" => "θ", "vartheta" => "ϑ", "iota" => "ι", "kappa" => "κ",
    "lambda" => "λ", "mu" => "μ", "nu" => "ν", "xi" => "ξ", "pi" => "π",
    "rho" => "ρ", "varrho" => "ϱ", "sigma" => "σ", "varsigma" => "ς",
    "tau" => "τ", "upsilon" => "υ", "phi" => "φ", "varphi" => "ϕ",
    "chi" => "χ", "psi" => "ψ", "omega" => "ω",
    "Gamma" => "Γ", "Delta" => "Δ", "Theta" => "Θ", "Lambda" => "Λ",
    "Xi" => "Ξ", "Pi" => "Π", "Sigma" => "Σ", "Upsilon" => "Υ",
    "Phi" => "Φ", "Psi" => "Ψ", "Omega" => "Ω", "ell" => "ℓ",
)

# LaTeX function command => Julia function name
const FUNCTIONS = Dict(
    "sin" => "sin", "cos" => "cos", "tan" => "tan",
    "sinh" => "sinh", "cosh" => "cosh", "tanh" => "tanh",
    "arcsin" => "asin", "arccos" => "acos", "arctan" => "atan",
    "exp" => "exp", "log" => "log", "ln" => "log", "sqrt" => "sqrt",
)

# \frac{A}{B} -> (A)/(B), with arbitrary braces and nesting inside A
# and B: the last \frac in the string contains no further \frac, so
# converting from the back needs no recursion.
function convert_fractions(s::String)
    while !isempty((matches = collect(eachmatch(r"\\[dt]?frac\s*\{", s));))
        m = last(matches)
        num_open = m.offset + ncodeunits(m.match) - 1   # index of "{"
        num_close = matching_brace(s, num_open)
        num_close === nothing && error("unbalanced braces in \\frac: $s")
        den_open = findnext(!isspace, s, nextind(s, num_close))
        (den_open === nothing || s[den_open] != '{') && error("\\frac without {denominator}: $s")
        den_close = matching_brace(s, den_open)
        den_close === nothing && error("unbalanced braces in \\frac: $s")
        s = string(s[1:prevind(s, m.offset)],
                   "(", s[nextind(s, num_open):prevind(s, num_close)], ")/(",
                   s[nextind(s, den_open):prevind(s, den_close)], ")",
                   s[nextind(s, den_close):end])
    end
    return s
end

# index of the "}" matching the "{" at index i, or nothing
function matching_brace(s::String, i::Int)
    depth = 0
    for j in i:lastindex(s)
        isvalid(s, j) || continue
        s[j] == '{' && (depth += 1)
        s[j] == '}' && (depth -= 1; depth == 0 && return j)
    end
    return nothing
end

function latex_to_julia(tex::AbstractString)
    s = String(tex)

    s = convert_fractions(s)

    # \left( ... \right) -> ( ... ),  brackets -> parentheses
    s = replace(s, r"\\(?:left|right)\s*(?=[()\[\]])" => "")
    s = replace(s, "[" => "(", "]" => ")")

    # products and spacing commands (before the Greek letters, whose
    # rule below would otherwise turn "\alpha\cdot x" into "α**x")
    s = replace(s, r"\\(?:cdot|times)(?![A-Za-z])" => "*")
    s = replace(s, r"\\(?:,|;|!|quad|qquad)" => " ")

    s = replace(s, r"\\([A-Za-z]+)(?![A-Za-z])" => m -> get(GREEK_LETTERS, m[2:end], m))
    greek = join(values(GREEK_LETTERS))
    s = replace(s, Regex("([$greek])\\s*(?=[A-Za-z\\\\$greek])") => s"\1*")

    s = replace(s, r"\\([A-Za-z]+)(?![A-Za-z])" => m -> get(FUNCTIONS, m[2:end], m))

    s = replace(s, r"_\{([A-Za-z0-9]+)\}" => s"_\1")

    s = replace(s, "{" => "(", "}" => ")")
    # stray spaces are removed
    s = replace(s, r"\s+" => "")

    s = replace(s, r"\^(\d+)(?=\p{L})" => s"^\1*")

    # "(a)(b)" is a function call and "(a)2" a syntax error in Julia --
    # make both products ("(a)b" is already read as a product)
    s = replace(s, r"\)(?=[(0-9])" => ")*")

    # A leftover "\" would be read as Julia's left-division operator
    # and silently give a wrong formula -- fail instead.
    m = match(r"\\[A-Za-z]+", s)
    m === nothing || error("unsupported LaTeX command $(m.match) in: $tex")

    return s
end
