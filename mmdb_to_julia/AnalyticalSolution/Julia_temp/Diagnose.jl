include("wikibase_helpers.jl")

const API = "https://portal.mardi4nfdi.de/w/api.php"
const QID = "Q6775627"

entity = wb_get_entity_claims(API, QID)
claims = get(entity, :claims, nothing)

if claims === nothing
    println("No claims found for ", QID, " -- check the QID and API URL.")
else
    # -----------------------------------------------------------
    # 1. List every qualifier property used anywhere on this item
    # -----------------------------------------------------------
    qualifier_pids = Set{String}()
    for (_, statements) in pairs(claims)
        for statement in statements
            qualifiers = get(statement, :qualifiers, nothing)
            qualifiers === nothing && continue
            for pid in keys(qualifiers)
                push!(qualifier_pids, String(pid))
            end
        end
    end

    qualifier_labels = wb_get_labels(API, collect(qualifier_pids))

    println("=== Qualifier properties found on ", QID, " ===")
    for (pid, label) in qualifier_labels
        println("  ", pid, ": ", label)
    end
    println()

    # -----------------------------------------------------------
    # 2. Find the PID(s) whose label looks like "object has role"
    # -----------------------------------------------------------
    role_pids = [pid for (pid, label) in qualifier_labels
                 if occursin("role", lowercase(label))]

    if isempty(role_pids)
        println("No qualifier property with 'role' in its label was found.")
        println("=> The role-based lookup in wikibase_helpers.jl cannot work")
        println("   until we know the correct property label/PID.")
    else
        println("=== Candidate 'role' properties: ", role_pids, " ===\n")

        # -------------------------------------------------------
        # 3. For each candidate role property, list every distinct
        #    role value (QID + label) that actually appears
        # -------------------------------------------------------
        for role_pid in role_pids
            role_pid_symbol = Symbol(role_pid)
            candidate_role_qids = Set{String}()

            for (_, statements) in pairs(claims)
                for statement in statements
                    qualifiers = get(statement, :qualifiers, nothing)
                    qualifiers === nothing && continue

                    role_qualifiers = get(qualifiers, role_pid_symbol, nothing)
                    role_qualifiers === nothing && continue

                    for qualifier in role_qualifiers
                        rq = entity_qid(qualifier)
                        rq === nothing || push!(candidate_role_qids, rq)
                    end
                end
            end

            role_value_labels = wb_get_labels(API, collect(candidate_role_qids))

            println("Property ", role_pid, " (", qualifier_labels[role_pid], ") has values:")
            for (qid, label) in role_value_labels
                println("  ", qid, ": ", label)
            end
            println()
        end
    end

    # -----------------------------------------------------------
    # 4. Also show, per top-level property, how many statements
    #    exist and how many carry qualifiers -- helps spot whether
    #    outputs are modelled as claims at all, and on which property
    # -----------------------------------------------------------
    println("=== Top-level properties with statement/qualifier counts ===")
    top_pids = Set{String}()
    for (pid, _) in pairs(claims)
        push!(top_pids, String(pid))
    end
    top_labels = wb_get_labels(API, collect(top_pids))

    for (pid, statements) in pairs(claims)
        n_with_qual = count(s -> get(s, :qualifiers, nothing) !== nothing, statements)
        println("  ", pid, " (", get(top_labels, String(pid), "?"), "): ",
                length(statements), " statement(s), ", n_with_qual, " with qualifiers")
    end
end
