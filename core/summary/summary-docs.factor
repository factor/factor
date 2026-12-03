IN: summary
USING: help.markup help.syntax kernel math strings ;

ARTICLE: "summary" "Converting objects to summary strings"
"Words for getting very brief descriptions of objects:"
{ $subsections
    summary
    safe-summary
    object-summary
    container-summary
    tuple-summary
} ;

HELP: summary
{ $values { "object" object } { "string" string } }
{ $contract "Outputs a brief description of the object." }
{ $notes "New methods can be defined by user code. Most often, this is used with error classes so that " { $link "debugger" } " can print friendlier error messages." } ;

HELP: object-summary
{ $values { "object" object } { "string" string } }
{ $description "Outputs the name of " { $snippet "object" } "'s class." } ;

HELP: container-summary
{ $values { "obj" object } { "size" integer } { "word" string } { "str" string } }
{ $description "Outputs a summary string for container " { $snippet "obj" } " formatted as its class name followed by " { $snippet "\" with \"" } ", " { $snippet "size" } ", and " { $snippet "word" } "." } ;

HELP: tuple-summary
{ $values { "object" object } { "string" string } }
{ $contract "Outputs a brief description of a tuple instance. Called by the " { $link tuple } " method of " { $link summary } "." } ;

HELP: safe-summary
{ $values { "object" object } { "string" string } }
{ $description "Calls " { $link summary } " on " { $snippet "object" } ", catching any error and returning a fallback string naming the object's class instead." } ;

ABOUT: "summary"
