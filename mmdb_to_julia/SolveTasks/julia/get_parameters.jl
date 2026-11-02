include("helpers_wikibase.jl")

# Items with numeric values (P1566), recognized by the role qualifier
# (see get_role_values in helpers_wikibase.jl). Only the role differs:

# model parameters (Q6480341); one of them may have several values
get_parameters(api::String, qid::String; lang::String = "en") =
    get_role_values(api, qid; role_qid = "Q6480341", lang = lang)

# constants (Q6480317); exactly one value each
get_constants(api::String, qid::String; lang::String = "en") =
    get_role_values(api, qid; role_qid = "Q6480317", lang = lang)
