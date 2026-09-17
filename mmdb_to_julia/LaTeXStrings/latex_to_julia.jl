# ------------------------------------------------------------------
# A minimal LaTeX -> Julia-syntax translator for this formula's
# constructs (fractions, superscripts/subscripts, trig, sqrt).
# This is intentionally narrow -- general LaTeX parsing is a much
# bigger project -- but covers what Kirsch-style formulas need.
# ------------------------------------------------------------------
function latex_to_julia(tex::String)
    s = tex

    # \frac{A}{B} -> (A)/(B)   (handles one level of nesting via regex passes)
    frac_pattern = r"\\frac\{([^{}]+)\}\{([^{}]+)\}"
    while occursin(frac_pattern, s)
        s = replace(s, frac_pattern => s"(\1)/(\2)")
    end

    # \sigma_{rr} -> σ_rr   (subscripted symbols -> underscore names)
    s = replace(s, r"\\sigma_\{([a-zA-Z]+)\}" => s"σ_\1")
    s = replace(s, r"\\theta" => "θ")

    # x^2 -> x^2 (already valid), but \(...\) grouping -> (...)
    s = replace(s, "\\left(" => "(")
    s = replace(s, "\\right)" => ")")

    # \cos(...) -> cos(...), \arctan(...) -> atan(...)
    s = replace(s, "\\cos" => "cos")
    s = replace(s, "\\arctan" => "atan")

    # remove remaining backslash-commands' braces, stray spaces
    s = replace(s, "{" => "(")
    s = replace(s, "}" => ")")
    s = replace(s, r"\s+" => "")

    return s
end