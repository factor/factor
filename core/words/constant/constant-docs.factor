USING: help.markup help.syntax kernel words words.constant ;
IN: words.constant

ARTICLE: "words.constant" "Constants"
"There is a syntax for defining words which push literals on the stack."
$nl
"Define a new word that pushes a literal on the stack:"
{ $subsections POSTPONE: CONSTANT: }
"Define a constant at run-time:"
{ $subsections define-constant }
"The class of constant words:"
{ $subsections constant } ;

ABOUT: "words.constant"

HELP: constant
{ $class-description "The class of words defined as constants via " { $link POSTPONE: CONSTANT: } " or " { $link define-constant } "." } ;

HELP: define-constant
{ $values { "word" word } { "value" object } }
{ $description "Defines " { $snippet "word" } " as an inline constant word that pushes " { $snippet "value" } " onto the stack." } ;
