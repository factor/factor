USING: compiler.tree effects help.markup help.syntax kernel math quotations ;
IN: stack-checker.recursive-state

HELP: recursive-quotation?
{ $values { "quot" quotation } { "?" boolean } }
{ $description "Checks if the quotation is among the registered recursive quotations." } ;

ARTICLE: "stack-checker.recursive-state" "Stack checker recursive state tracking"
"The " { $vocab-link "stack-checker.recursive-state" } " vocabulary tracks nested local quotations and inline words during stack effect inference to detect recursion."
{ $subsections
    recursive-quotation?
} ;

ABOUT: "stack-checker.recursive-state"
