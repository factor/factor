USING: assocs effects fry generic.parser help.markup help.syntax
kernel locals locals.rewrite locals.types parser quotations
sequences strings vocabs.parser words ;
IN: locals.parser

HELP: in-lambda?
{ $var-description { $link t } " if we're currently parsing a lambda with lexical variables." } ;

HELP: ?rewrite-closures
{ $values { "form" object } { "form'" object } }
{ $description "If " { $link in-lambda? } " is true, wraps " { $snippet "form" } " in a one-element array so an enclosing lexical scope will rewrite it; otherwise rewrites " { $snippet "form" } " immediately with " { $link rewrite-closures } "." } ;

HELP: invalid-local-name
{ $error-description "Thrown by " { $link check-local-name } " when a local variable name is invalid (such as " { $snippet "\"]\"" } " or " { $snippet "\"]!\"" } ")." }
{ $slots
    { "name" "the invalid local variable name string" }
} ;

HELP: check-local-name
{ $values { "name" string } }
{ $description "Validates that " { $snippet "name" } " is a permitted local variable name, throwing " { $link invalid-local-name } " if it is " { $snippet "\"]\"" } " or " { $snippet "\"]!\"" } "." } ;

HELP: make-local
{ $values { "name" string } { "word" word } }
{ $description "Creates a local variable word for " { $snippet "name" } " (an immutable " { $link local } ", or a " { $link local-reader } " and paired " { $link local-writer } " if " { $snippet "name" } " ends with " { $snippet "\"!\"" } ") and records the binding(s) in the current " { $vocab-link "make" } " assoc." } ;

HELP: make-locals
{ $values
    { "seq" sequence }
    { "words" sequence }
    { "assoc" assoc }
}
{ $description "Converts a sequence of local variable name strings into a sequence of local variable words and an assoc mapping variable names to their local words." } ;

HELP: parse-local-defs
{ $values { "words" sequence } { "assoc" assoc } }
{ $description "Parses local variable names up to a " { $snippet "\"|\"" } " delimiter and converts them using " { $link make-locals } "." } ;

HELP: lambda-parser
{ $class-description "Singleton parser class used as the " { $link quotation-parser } " inside lexical scopes so that nested quotations and tuple literals containing local variables are parsed as lexical forms." } ;

HELP: with-lambda-scope
{ $values { "assoc" "local variables" } { "reader-quot" quotation } { "quot" quotation } }
{ $description "Runs the quotation in a lambda scope. That means that any local variables are available for lookup in the " { $link manifest } ", but are cleaned up after the quotation finishes." } ;

HELP: with-fry-scope
{ $values { "quot" quotation } }
{ $description "Calls " { $snippet "quot" } " inside a lexical parsing scope. If not already inside a lambda scope (" { $link in-lambda? } "), wraps the parsed result in a " { $link let } " form and rewrites closures." } ;

HELP: parse-fry
{ $values
    { "reader-quot" { $quotation ( -- object ) } }
    { "quot" quotation }
}
{ $description "Parses a fried form by calling " { $snippet "reader-quot" } " inside " { $link with-fry-scope } " with " { $link in-fry? } " set to " { $link t } ", then expands it with " { $link fry } "." } ;

HELP: parse-fry-form
{ $values
    { "opener" word }
    { "reader-quot" { $quotation ( -- object ) } }
    { "finish-quot" quotation }
    { "quot" quotation }
}
{ $description "Parses a fried form introduced by " { $snippet "opener" } " using " { $snippet "reader-quot" } " inside " { $link with-fry-scope } " with " { $link in-fry? } " set to " { $link t } ", expands it with " { $link fry } " followed by " { $snippet "finish-quot" } ", and wraps the source and expanded body in a " { $link fry-form } " inside a quotation." } ;

HELP: (parse-lambda)
{ $values { "assoc" assoc } { "quot" quotation } }
{ $description "Parses tokens until " { $link POSTPONE: ] } " inside a lambda scope initialized with the local variable bindings in " { $snippet "assoc" } "." } ;

HELP: parse-lambda
{ $values { "lambda" object } }
{ $description "Parses a " { $link POSTPONE: [| } " lambda form, wraps its parameters and body in a " { $link lambda } ", and rewrites closures via " { $link ?rewrite-closures } "." } ;

HELP: parse-multi-def
{ $values { "multi-def" multi-def } { "assoc" assoc } }
{ $description "Parses multiple local variable names up to " { $snippet "\")\"" } " for a " { $snippet ":> ( ... )" } " binding, outputting a " { $link multi-def } " and the assoc of new bindings." } ;

HELP: parse-single-def
{ $values
    { "name" string }
    { "def" multi-def }
    { "assoc" assoc }
}
{ $description "Creates a single local variable definition " { $snippet "def" } " and binding " { $snippet "assoc" } " for " { $snippet "name" } "." } ;

HELP: update-locals
{ $values { "assoc" assoc } }
{ $description "Merges " { $snippet "assoc" } " of newly bound local variables into the innermost lexical scope's word table in the parser manifest." } ;

HELP: parse-def
{ $values
  { "name/paren" string }
  { "def" multi-def }
}
{ $description "Parses the lexical variable bindings following a " { $link POSTPONE: :> } " token." } ;

HELP: parse-let
{ $values { "form" object } }
{ $description "Parses the body of a " { $link POSTPONE: [let } " form until " { $link POSTPONE: ] } ", wraps it in a " { $link let } ", and rewrites closures via " { $link ?rewrite-closures } "." } ;

HELP: parse-locals
{ $values
    { "effect" effect }
    { "vars" sequence }
    { "assoc" assoc }
}
{ $description "Scans a stack effect declaration and creates local variable words and a name-to-word assoc from its input parameter names." } ;

HELP: (parse-locals-definition)
{ $values
    { "effect" effect }
    { "vars" sequence }
    { "assoc" assoc }
    { "reader-quot" quotation }
    { "word" word }
    { "quot" quotation }
}
{ $description "Parses the body of a locals definition for " { $snippet "word" } " using " { $snippet "reader-quot" } " in a lambda scope, stores the resulting " { $link lambda } " in " { $snippet "word" } "'s " { $snippet "\"lambda\"" } " property, and rewrites the body into an ordinary quotation." } ;

HELP: parse-locals-definition
{ $values
    { "word" word }
    { "reader-quot" quotation }
    { "quot" quotation }
    { "effect" effect }
}
{ $description "Scans a stack effect with " { $link parse-locals } " and parses and rewrites the body of a locals definition for " { $snippet "word" } " using " { $snippet "reader-quot" } "." } ;

HELP: parse-locals-method-definition
{ $values
    { "word" word }
    { "reader" quotation }
    { "quot" quotation }
    { "effect" effect }
}
{ $description "Like " { $link parse-locals-definition } ", but also validates the scanned stack effect against the generic word's method effect using " { $link check-method-effect } "." } ;

HELP: (::)
{ $values
    { "word" word }
    { "def" quotation }
    { "effect" effect }
}
{ $description "Parses a " { $link POSTPONE: :: } " word definition (scanning the new word, stack effect, and body with lexical variables) within a definition scope." } ;

HELP: (M::)
{ $values { "word" word } { "def" quotation } }
{ $description "Parses an " { $link POSTPONE: M:: } " method definition (scanning the method, stack effect, and body with lexical variables) within a method definition scope." } ;

ARTICLE: "locals.parser" "Utility words used by locals parsing words"
"The " { $vocab-link "locals.parser" } " vocabulary implements parser utilities for lexical variable forms and definitions."
$nl
"Lexical scope management:"
{ $subsections
    in-lambda?
    lambda-parser
    with-lambda-scope
    ?rewrite-closures
    update-locals
}
"Creating and validating local variable names:"
{ $subsections
    check-local-name
    invalid-local-name
    make-local
    make-locals
    parse-local-defs
}
"Parsing variable assignments and lexical forms:"
{ $subsections
    parse-def
    parse-multi-def
    parse-single-def
    (parse-lambda)
    parse-lambda
    parse-let
}
"Parsing fried forms with lexical scope:"
{ $subsections
    with-fry-scope
    parse-fry
    parse-fry-form
}
"Parsers for word and method definitions:"
{ $subsections
    parse-locals
    (parse-locals-definition)
    parse-locals-definition
    parse-locals-method-definition
    (::)
    (M::)
} ;

ABOUT: "locals.parser"
