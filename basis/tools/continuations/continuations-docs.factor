IN: tools.continuations
USING: help.markup help.syntax ;

HELP: break
{ $description "A breakpoint. When this word is executed, the walker tool opens with execution suspended at the breakpoint's location." }
{ $see-also "ui-walker" } ;

ARTICLE: "tools.continuations" "Continuation-based breakpoints and stepping"
"The " { $vocab-link "tools.continuations" } " vocabulary provides continuation-based breakpoints and single-stepping support with break hooks and quotation breakpoint insertion."
{ $subsections
    break
} ;

ABOUT: "tools.continuations"
