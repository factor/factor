USING: help.markup help.syntax vm quotations tools.dispatch ;
IN: tools.dispatch

HELP: last-dispatch-stats
{ $var-description "A " { $link dispatch-statistics } " instance, set by " { $link collect-dispatch-stats } "." } ;

HELP: dispatch-stats.
{ $description "Prints method dispatch statistics from the last call to " { $link collect-dispatch-stats } "." } ;

ARTICLE: "tools.dispatch" "Generic dispatch statistics reporting"
"The " { $vocab-link "tools.dispatch" } " vocabulary provides primitives and reporting words to collect and display generic dispatch cache and transition statistics." ;

ABOUT: "tools.dispatch"
