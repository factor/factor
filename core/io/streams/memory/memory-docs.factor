! Copyright (C) 2008 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: alien help.markup help.syntax io quotations ;
IN: io.streams.memory

HELP: memory-stream
{ $class-description "A binary input stream that reads bytes sequentially from raw memory referenced by an alien pointer." }
{ $slots
    { "alien" { "a " { $link c-ptr } " pointing to the next byte to be read" } }
} ;

HELP: <memory-stream>
{ $values { "alien" c-ptr } { "memory-stream" memory-stream } }
{ $description "Creates a new " { $link memory-stream } " that reads bytes starting at the address given by " { $snippet "alien" } "." } ;

HELP: with-memory-reader
{ $values { "alien" c-ptr } { "quot" quotation } }
{ $description "Calls " { $snippet "quot" } " in a new dynamic scope with " { $link input-stream } " rebound to a " { $link memory-stream } " reading bytes starting at " { $snippet "alien" } "." } ;

ARTICLE: "io.streams.memory" "Memory streams"
"The " { $vocab-link "io.streams.memory" } " vocabulary implements a binary input stream for reading bytes sequentially from a raw memory address."
{ $subsections
    memory-stream
    <memory-stream>
    with-memory-reader
} ;

ABOUT: "io.streams.memory"
