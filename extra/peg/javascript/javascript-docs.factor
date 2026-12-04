! Copyright (C) 2007 Chris Double.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax strings ;
IN: peg.javascript

HELP: parse-javascript
{ $values
  { "input" string }
  { "ast" "a JavaScript abstract syntax tree" }
}
{ $description
    "Parse the input string using the JavaScript parser. Throws an error if "
    "the string does not contain valid JavaScript. Returns the abstract syntax tree "
    "if successful." } ;

ARTICLE: "peg.javascript" "PEG-based JavaScript parser"
"The " { $vocab-link "peg.javascript" } " vocabulary implements a JavaScript parser using PEG grammars and defines AST tuple types for JavaScript language constructs." ;

ABOUT: "peg.javascript"
