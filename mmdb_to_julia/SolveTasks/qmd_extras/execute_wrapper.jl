# The original execute() is renamed to _execute_impl() when the qmd is built.
# This wrapper shows its printed output as HTML with clickable QIDs.
function execute(qid::String; interactive::Bool = false)
    return with_captured_output(() -> _execute_impl(qid; interactive = interactive))
end
