! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: arrays help.markup help.syntax kernel math ;
IN: locals.backend

HELP: load-local
{ $values { "obj" object } }
{ $description "Pushes " { $snippet "obj" } " from the data stack onto the retain stack as a local variable." } ;

HELP: load-locals
{ $values { "n" fixnum } }
{ $description "Moves the top " { $snippet "n" } " values from the data stack onto the retain stack as local variables." } ;

HELP: get-local
{ $values { "n" fixnum } { "obj" object } }
{ $description "Reads a local variable from the retain stack at offset " { $snippet "n" } " relative to the top of the retain stack (where " { $snippet "0" } " is the top local, " { $snippet "-1" } " is the next local down, and so on) and pushes it onto the data stack." } ;

HELP: drop-locals
{ $values { "n" fixnum } }
{ $description "Drops the top " { $snippet "n" } " local variables from the retain stack." } ;

HELP: local-value
{ $values { "box" array } { "value" object } }
{ $description "Reads the current value stored in a single-element array " { $snippet "box" } " representing a mutable lexical variable." } ;

HELP: set-local-value
{ $values { "value" object } { "box" array } }
{ $description "Stores " { $snippet "value" } " into the single-element array " { $snippet "box" } " representing a mutable lexical variable." } ;

ARTICLE: "locals.backend" "Locals backend primitives"
"The " { $vocab-link "locals.backend" } " vocabulary defines low-level retain stack primitives and mutable cell accessors used by the " { $vocab-link "locals.rewrite" } " pass to implement lexical variables."
$nl
"Retain stack local variable primitives:"
{ $subsections
    load-local
    load-locals
    get-local
    drop-locals
}
"Mutable variable box accessors:"
{ $subsections
    local-value
    set-local-value
} ;

ABOUT: "locals.backend"
