include("helpers_wikibase.jl")

# Items with a LaTeX "defining formula" and "in defining formula" symbols,
# recognized by the qualifier "object has role" (see get_role_formulas in
# helpers_wikibase.jl). Only the role differs:

# analytical solutions
get_formulas_ana(api::String, qid::String; lang::String = "en") =
    get_role_formulas(api, qid; role_qid = "Q6775641", lang = lang)

# constraints (inequalities restricting the computational domain)
get_constraints(api::String, qid::String; lang::String = "en") =
    get_role_formulas(api, qid; role_qid = "Q6534262", lang = lang)

# governing equations (the ODEs) of an initial value problem
get_formulas_ivp(api::String, qid::String; lang::String = "en") =
    get_role_formulas(api, qid; role_qid = "Q7270342", lang = lang)

# initial conditions of an initial value problem, e.g. S(0) = S_0;
# the actual initial values (S_0) are parameters
get_values_ivp(api::String, qid::String; lang::String = "en") =
    get_role_formulas(api, qid; role_qid = "Q6534264", lang = lang)

# definitions of quantities (role "definition", Q7268735), e.g.
# v_\infty \equiv \sqrt{\frac{2mg}{\rho c_d A}}: used for symbols that are not given
# otherwise (see helpers_definitions.jl)
get_definitions(api::String, qid::String; lang::String = "en") =
    get_role_formulas(api, qid; role_qid = "Q7268735", lang = lang)
