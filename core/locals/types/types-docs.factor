! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax kernel quotations sequences strings
words ;
IN: locals.types

HELP: lambda
{ $class-description "Tuple class representing a parsed lexical quotation or definition body with bound input parameters." }
{ $slots
    { "vars" "a sequence of local variable words bound on entry" }
    { "body" "a quotation containing the lambda body" }
} ;

HELP: <lambda>
{ $values
    { "vars" sequence }
    { "body" quotation }
    { "lambda" lambda }
}
{ $description "Constructs a new " { $link lambda } " instance with parameter list " { $snippet "vars" } " and body " { $snippet "body" } "." } ;

HELP: let
{ $class-description "Tuple class representing a parsed " { $snippet "[let" } " lexical scope form." }
{ $slots
    { "body" "a quotation containing the body of the lexical scope" }
} ;

HELP: <let>
{ $values { "body" quotation } { "let" let } }
{ $description "Constructs a new " { $link let } " instance with body " { $snippet "body" } "." } ;

HELP: fry-form
{ $class-description "Tuple class representing a parsed fried quotation within a lexical scope before it is turned into a fry word." }
{ $slots
    { "source" "a two-element sequence containing the fry opener and unexpanded source form" }
    { "body" "a quotation containing the expanded fry body" }
} ;

HELP: <fry-form>
{ $values
    { "source" sequence }
    { "body" quotation }
    { "fry-form" fry-form }
}
{ $description "Constructs a new " { $link fry-form } " instance recording " { $snippet "source" } " and expanded " { $snippet "body" } "." } ;

HELP: tuple-template
{ $class-description "Tuple class representing a tuple literal parsed inside a lexical scope whose slot values contain local variables and must be constructed at run time." }
{ $slots
    { "class" "the tuple class to instantiate" }
    { "values" "a sequence of slot value expressions" }
} ;

HELP: quote
{ $class-description "Tuple class wrapping a free local variable passed into a closure so that it is captured by value (or by box for mutable locals) without unboxing." }
{ $slots
    { "local" "the wrapped local variable word" }
} ;

HELP: <quote>
{ $values { "local" word } { "quote" quote } }
{ $description "Constructs a new " { $link quote } " wrapping " { $snippet "local" } "." } ;

HELP: unquote
{ $values { "quote" object } { "local" object } }
{ $description "If " { $snippet "quote" } " is a " { $link quote } " instance, outputs its underlying " { $snippet "local" } " slot; otherwise outputs " { $snippet "quote" } " unchanged." } ;

HELP: multi-def
{ $class-description "Tuple class representing a binding of one or more local variables." }
{ $slots
    { "locals" "a sequence of local variable words to bind" }
} ;

HELP: <multi-def>
{ $values { "locals" sequence } { "multi-def" multi-def } }
{ $description "Constructs a new " { $link multi-def } " binding the variables in " { $snippet "locals" } "." } ;

HELP: <def>
{ $values { "local" word } { "def" multi-def } }
{ $description "Constructs a single-variable " { $link multi-def } " binding " { $snippet "local" } "." } ;

HELP: local
{ $class-description "Predicate class of uninterned words representing immutable lexical variables (words with the " { $snippet "\"local?\"" } " word property set)." } ;

HELP: <local>
{ $values { "name" string } { "word" local } }
{ $description "Creates a new uninterned " { $link local } " word with the given " { $snippet "name" } "." } ;

HELP: local-reader
{ $class-description "Predicate class of uninterned words representing readers for mutable lexical variables (words with the " { $snippet "\"local-reader?\"" } " word property set)." } ;

HELP: <local-reader>
{ $values { "name" string } { "word" local-reader } }
{ $description "Creates a new uninterned " { $link local-reader } " word with the given " { $snippet "name" } "." } ;

HELP: local-writer
{ $class-description "Predicate class of uninterned words representing writers for mutable lexical variables (words with the " { $snippet "\"local-writer?\"" } " word property set)." } ;

HELP: <local-writer>
{ $values { "reader" local-reader } { "word" local-writer } }
{ $description "Creates a new uninterned " { $link local-writer } " word paired with " { $snippet "reader" } ", named by appending " { $snippet "\"!\"" } " to the reader's name and cross-linking their " { $snippet "\"local-reader\"" } " and " { $snippet "\"local-writer\"" } " word properties." } ;

HELP: lexical
{ $class-description "Union class of lexical variable words: " { $link local } ", " { $link local-reader } ", and " { $link local-writer } "." } ;

HELP: special
{ $class-description "Union class of special local AST elements: " { $link lexical } " words and " { $link quote } " wrappers." } ;

ARTICLE: "locals.types" "Locals data types"
"The " { $vocab-link "locals.types" } " vocabulary defines the AST tuple types, local variable word classes, and union classes used by " { $vocab-link "locals.parser" } " and " { $vocab-link "locals.rewrite" } "."
$nl
"Parsed lexical forms:"
{ $subsections
    lambda
    <lambda>
    let
    <let>
    fry-form
    <fry-form>
    tuple-template
}
"Variable bindings and closure quotes:"
{ $subsections
    multi-def
    <multi-def>
    <def>
    quote
    <quote>
    unquote
}
"Local variable word classes and constructors:"
{ $subsections
    local
    <local>
    local-reader
    <local-reader>
    local-writer
    <local-writer>
    lexical
    special
} ;

ABOUT: "locals.types"
