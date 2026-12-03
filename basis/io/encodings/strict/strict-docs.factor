! Copyright (C) 2008 Daniel Ehrenberg
! See https://factorcode.org/license.txt for BSD license.
USING: help.syntax help.markup ;
IN: io.encodings.strict

HELP: strict
{ $values { "code" "an encoding descriptor" } { "strict-state" "a strict encoding descriptor" } }
{ $description "Makes an encoding strict, that is, in the presence of a malformed code point, an error is thrown. Note that the existence of a replacement character in a file (U+FFFD) also throws an error." } ;

ARTICLE: "io.encodings.strict" "Strict character encoding error wrapper"
"The " { $vocab-link "io.encodings.strict" } " vocabulary wraps character encodings to raise a decode error whenever a replacement character is decoded."
{ $subsections
    strict
} ;

ABOUT: "io.encodings.strict"
