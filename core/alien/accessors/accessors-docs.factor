USING: alien help.markup help.syntax kernel math ;
IN: alien.accessors

HELP: alien-signed-1
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" fixnum } }
{ $description "Reads a signed 8-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-unsigned-1
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" fixnum } }
{ $description "Reads an unsigned 8-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-signed-2
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" fixnum } }
{ $description "Reads a signed 16-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-unsigned-2
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" fixnum } }
{ $description "Reads an unsigned 16-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-signed-4
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" integer } }
{ $description "Reads a signed 32-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-unsigned-4
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" integer } }
{ $description "Reads an unsigned 32-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-signed-8
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" integer } }
{ $description "Reads a signed 64-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-unsigned-8
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" integer } }
{ $description "Reads an unsigned 64-bit integer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-signed-cell
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" integer } }
{ $description "Reads a signed cell-sized integer (4 bytes on 32-bit platforms, 8 bytes on 64-bit platforms) at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-unsigned-cell
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" integer } }
{ $description "Reads an unsigned cell-sized integer (4 bytes on 32-bit platforms, 8 bytes on 64-bit platforms) at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-cell
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" pinned-c-ptr } }
{ $description "Reads a pointer (cell-sized memory address) at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } ", outputting an " { $link alien } " or " { $link f } " if the address is zero." } ;

HELP: alien-float
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" float } }
{ $description "Reads a single-precision IEEE 754 floating-point number (4 bytes) at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: alien-double
{ $values { "c-ptr" c-ptr } { "n" integer } { "value" float } }
{ $description "Reads a double-precision IEEE 754 floating-point number (8 bytes) at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." } ;

HELP: set-alien-signed-1
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes a signed 8-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-unsigned-1
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes an unsigned 8-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-signed-2
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes a signed 16-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-unsigned-2
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes an unsigned 16-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-signed-4
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes a signed 32-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-unsigned-4
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes an unsigned 32-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-signed-8
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes a signed 64-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-unsigned-8
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes an unsigned 64-bit integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-signed-cell
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes a signed cell-sized integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-unsigned-cell
{ $values { "value" integer } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes an unsigned cell-sized integer " { $snippet "value" } " at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-cell
{ $values { "value" pinned-c-ptr } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes the raw memory address of " { $snippet "value" } " (or zero if " { $link f } ") as a cell-sized pointer at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-float
{ $values { "value" float } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes " { $snippet "value" } " as a single-precision IEEE 754 floating-point number (4 bytes) at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

HELP: set-alien-double
{ $values { "value" float } { "c-ptr" c-ptr } { "n" integer } }
{ $description "Writes " { $snippet "value" } " as a double-precision IEEE 754 floating-point number (8 bytes) at byte offset " { $snippet "n" } " from " { $snippet "c-ptr" } "." }
{ $side-effects "c-ptr" } ;

ARTICLE: "reading-writing-memory" "Reading and writing memory directly"
"The " { $vocab-link "alien.accessors" } " vocabulary defines low-level primitives for reading and writing typed values at arbitrary byte offsets from a " { $link c-ptr } "."
$nl
"Numerical values and pointers can be read from memory addresses and converted to Factor objects using the typed memory accessor words:"
{ $subsections
    alien-signed-1
    alien-unsigned-1
    alien-signed-2
    alien-unsigned-2
    alien-signed-4
    alien-unsigned-4
    alien-signed-cell
    alien-unsigned-cell
    alien-signed-8
    alien-unsigned-8
    alien-cell
    alien-float
    alien-double
}
"Factor numbers and pointers can also be converted to C values and stored to memory:"
{ $subsections
    set-alien-signed-1
    set-alien-unsigned-1
    set-alien-signed-2
    set-alien-unsigned-2
    set-alien-signed-4
    set-alien-unsigned-4
    set-alien-signed-cell
    set-alien-unsigned-cell
    set-alien-signed-8
    set-alien-unsigned-8
    set-alien-cell
    set-alien-float
    set-alien-double
} ;

ABOUT: "reading-writing-memory"
