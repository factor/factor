USING: assocs help.markup help.syntax math ;
IN: stack-checker.branches

HELP: collect-variables
{ $values { "branch-in" integer } { "branch-out" integer } { "knowns" assoc } { "result" branch-result } }
{ $description "Gathers branch inference state into a " { $link branch-result } " tuple, including the input and output counts of the branch quotation itself. Unbalanced-branch diagnostics use these counts to report the local effect, excluding the selector and untouched caller values." } ;

ARTICLE: "stack-checker.branches" "Stack effect inference for conditionals"
"The " { $vocab-link "stack-checker.branches" } " vocabulary implements stack effect inference and branch unification for conditional quotations and terminated branches."
{ $subsections
    collect-variables
} ;

ABOUT: "stack-checker.branches"
