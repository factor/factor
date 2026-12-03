USING: classes effects effects.parser generic help.markup
help.syntax kernel quotations words ;
IN: generic.parser

ARTICLE: "generic.parser" "Utilities for generic word and method defining parsing words"
"The " { $vocab-link "generic.parser" } " vocabulary provides parsing helpers used by " { $link POSTPONE: GENERIC: } ", " { $link POSTPONE: GENERIC#: } ", " { $link POSTPONE: HOOK: } ", " { $link POSTPONE: MATH: } ", and " { $link POSTPONE: M: } "."
$nl
"Defining generic words:"
{ $subsections
    scan-new-generic
    (GENERIC:)
}
"Defining and parsing methods:"
{ $subsections
    create-method-in
    define-inline-method
    scan-new-method
    parse-method-definition
    (M:)
    with-method-definition
    current-method
    not-in-a-method-error
}
"Method stack effect checking:"
{ $subsections
    generic-effect
    method-effect=
    check-method-effect
    bad-method-effect
} ;

ABOUT: "generic.parser"

HELP: not-in-a-method-error
{ $description "Throws a " { $link not-in-a-method-error } " error." }
{ $error-description "Thrown when " { $link POSTPONE: call-next-method } " is used outside of a method definition." } ;

HELP: scan-new-generic
{ $values { "word" word } }
{ $description "Scans a new word name for a generic word definition and resets any previous definition on it." }
$parsing-note ;

HELP: (GENERIC:)
{ $values { "quot" quotation } }
{ $description "Helper for generic-defining parsing words. Scans a new generic word name, calls " { $snippet "quot" } " to produce a method combination, scans the stack effect declaration, and defines the generic word with " { $link define-generic } "." }
$parsing-note ;

HELP: create-method-in
{ $values { "class" class } { "generic" generic } { "method" method } }
{ $description "Creates or looks up a method on " { $snippet "generic" } " for " { $snippet "class" } ", sets it as the last defined word, and saves its source location." } ;

HELP: define-inline-method
{ $values { "class" class } { "generic" generic } { "quot" quotation } }
{ $description "Creates a method on " { $snippet "generic" } " for " { $snippet "class" } " via " { $link create-method-in } ", defines it with " { $snippet "quot" } ", and marks it as inline." } ;

HELP: scan-new-method
{ $values { "method" method } }
{ $description "Scans a class name and a generic word name from the input stream and creates the corresponding method word via " { $link create-method-in } "." }
$parsing-note ;

HELP: current-method
{ $var-description "Holds the " { $link method } " currently being parsed inside " { $link with-method-definition } ", or " { $link f } " outside of a method definition. Used by " { $link POSTPONE: call-next-method } "." } ;

HELP: with-method-definition
{ $values { "method" method } { "quot" quotation } }
{ $description "Calls " { $snippet "quot" } " with " { $link current-method } " set to " { $snippet "method" } ", then resets " { $link current-method } " to " { $link f } "." } ;

HELP: generic-effect
{ $values { "word" word } { "effect" effect } }
{ $description "Gets the declared stack effect of the generic word owning the method " { $snippet "word" } "." } ;

HELP: method-effect=
{ $values { "method-effect" effect } { "generic-effect" effect } { "?" boolean } }
{ $description "Tests if an optional stack effect declaration " { $snippet "method-effect" } " on a method is compatible with " { $snippet "generic-effect" } ": they must have the same number of inputs, and either " { $snippet "method-effect" } " terminates or they have the same number of outputs." } ;

HELP: bad-method-effect
{ $values { "effect" effect } { "expected-effect" effect } }
{ $description "Throws a " { $link bad-method-effect } " error." }
{ $error-description "Thrown by " { $link check-method-effect } " when a method's declared stack effect " { $snippet "effect" } " does not match its generic word's stack effect " { $snippet "expected-effect" } "." } ;

HELP: check-method-effect
{ $values { "effect" effect } }
{ $description "Checks that " { $snippet "effect" } " is compatible with the declared stack effect of the current method's generic word using " { $link method-effect= } "." }
{ $errors "Throws a " { $link bad-method-effect } " error if the stack effects are not compatible." } ;

HELP: parse-method-definition
{ $values { "quot" quotation } }
{ $description "Parses a method body up to " { $link POSTPONE: ; } ", accepting and validating an optional stack effect declaration." }
$parsing-note ;

HELP: (M:)
{ $values { "method" method } { "def" quotation } }
{ $description "Parses a method definition header and body inside " { $link with-definition } " and " { $link with-method-definition } ", outputting the new " { $snippet "method" } " word and its body quotation " { $snippet "def" } "." }
$parsing-note ;
