# ------------------------------------------------------------------
# A minimal LaTeX -> Julia-syntax translator for simple
# constructs (fractions, superscripts/subscripts, trig, sqrt).
# This is intentionally narrow -- general LaTeX parsing is a much
# bigger project 
# ------------------------------------------------------------------
function latex_to_julia(tex::String; verbose::Bool=true)
    s = tex

    # Fractions
    frac_pattern = r"\\frac\{([^{}]+)\}\{([^{}]+)\}"
    while occursin(frac_pattern, s)
        s = replace(s, frac_pattern => s"(\1)/(\2)")
    end

    # Square root
    s = replace(s, r"\\sqrt" => "sqrt")

    # Greek letters
    s = replace(s, r"\\sigma" => "σ")
    s = replace(s, r"\\theta" => "θ")
    s = replace(s, r"\\omega" => "ω")
    s = replace(s, r"\\pi"    => "π")

    # Other letter-like symbols
    s = replace(s, r"\\ell" => "ℓ")

    # Left and right brackets
    s = replace(s, "\\left(" => "(")
    s = replace(s, "\\right)" => ")")
	
	# Add a multiplication sign * between two parenthesized groups
	s = replace(s, r"\)\s*\(" => ")*(")

    # Trigonometric and logarithm functions
    s = replace(s, "\\cos" => "cos")
    s = replace(s, "\\sin" => "sin")
    s = replace(s, "\\arctan" => "atan")
    s = replace(s, "\\log" => "log")

    # Remove remaining backslash-commands' braces, stray spaces
    s = replace(s, "{" => "(")
    s = replace(s, "}" => ")")
    s = replace(s, r"\s+" => "")

	verbose && println("  Converted from LaTeX to Julia: ", s)

    return s
end