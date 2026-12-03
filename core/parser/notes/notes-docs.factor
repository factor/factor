USING: help.markup help.syntax io parser.notes strings ;
IN: parser.notes

ARTICLE: "parser.notes" "Parser notes"
"The " { $vocab-link "parser.notes" } " vocabulary provides words for printing diagnostic notes during parsing."
{ $subsections
    parser-quiet?
    note.
} ;

ABOUT: "parser.notes"

HELP: parser-quiet?
{ $var-description "A boolean controlling whether the parser will print various notes. Switched on by default. If a source file is being run for its effect on " { $link output-stream } ", this variable should remain switched on, to prevent parser notes from polluting the output." } ;

HELP: note.
{ $values { "str" string } }
{ $description "Prints " { $snippet "str" } " as a parser note, prefixed with the current source file path and line number if available. Does nothing if " { $link parser-quiet? } " is set to a true value." } ;
