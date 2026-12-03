! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: classes compiler.units help.markup help.syntax strings
vocabs.parser words ;
IN: classes.parser

ARTICLE: "classes.parser" "Class parser words"
"The " { $vocab-link "classes.parser" } " vocabulary provides helper words used by class-defining parsing words to create class words and record their source locations."
{ $subsections
    scan-new-class
    create-class-in
    create-class
    save-class-location
} ;

ABOUT: "classes.parser"

HELP: save-class-location
{ $values { "class" word } }
{ $description "Records the current parser source location for " { $snippet "class" } " using " { $link remember-class } "." } ;

HELP: create-class
{ $values { "string" string } { "vocab" "a vocabulary specifier" } { "word" word } }
{ $description "Creates a new class word named " { $snippet "string" } " in " { $snippet "vocab" } ", marks it as a " { $link defining-class } ", sets it as the last parsed word, records its source location, and creates its corresponding predicate word." } ;

HELP: create-class-in
{ $values { "string" string } { "word" word } }
{ $description "Creates a new class word named " { $snippet "string" } " in the current vocabulary (" { $link current-vocab } ") using " { $link create-class } "." } ;

HELP: scan-new-class
{ $values { "word" word } }
{ $description "Scans the next token from the parser input as a word name and creates a new class word in the current vocabulary using " { $link create-class-in } "." } ;
