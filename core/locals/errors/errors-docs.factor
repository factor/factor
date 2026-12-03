! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax locals locals.backend ;
IN: locals.errors

HELP: >r/r>-in-lambda-error
{ $error-description "Thrown when explicit retain stack manipulation primitives (" { $link load-locals } ", " { $link get-local } ", or " { $link drop-locals } ") appear inside a lexical variable scope." } ;

HELP: let-form-in-literal-error
{ $error-description "Thrown when a " { $link POSTPONE: [let } " form appears inside a literal." } ;

HELP: local-writer-in-literal-error
{ $error-description "Thrown when a mutable local variable writer word appears inside a literal." } ;

HELP: :>-outside-lambda-error
{ $error-description "Thrown when " { $link POSTPONE: :> } " is used outside of a lexical scope established by " { $link POSTPONE: [let } ", " { $link POSTPONE: [| } ", or " { $link POSTPONE: :: } " forms." } ;

HELP: bad-local
{ $error-description "Internal error thrown when a local variable referenced during rewriting cannot be found in the current lexical bindings." }
{ $slots
    { "args" "the sequence of bound locals in scope" }
    { "obj" "the unbound local object" }
} ;

HELP: bad-rewrite
{ $error-description "Internal error thrown when rewriting a locals definition produces an unexpected form." }
{ $slots
    { "args" "context arguments for the failed rewrite" }
    { "obj" "the unexpected rewrite result" }
} ;

ARTICLE: "locals.errors" "Locals error conditions"
"The " { $vocab-link "locals.errors" } " vocabulary defines error conditions thrown while parsing and rewriting lexical variable forms."
$nl
"Syntax and usage errors:"
{ $subsections
    :>-outside-lambda-error
    >r/r>-in-lambda-error
    let-form-in-literal-error
    local-writer-in-literal-error
}
"Internal compiler errors:"
{ $subsections
    bad-local
    bad-rewrite
} ;

ABOUT: "locals.errors"
