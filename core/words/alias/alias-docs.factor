USING: help.markup help.syntax words words.alias ;
IN: words.alias

ARTICLE: "words.alias" "Word aliasing"
"There is a syntax for defining new names for existing words. This is useful for C library bindings, for example in the Win32 API, where words need to be renamed for symmetry."
$nl
"Define a new word that aliases another word:"
{ $subsections POSTPONE: ALIAS: }
"Define an alias at run-time:"
{ $subsections define-alias }
"The class of alias words:"
{ $subsections alias } ;

ABOUT: "words.alias"

HELP: alias
{ $class-description "The class of words defined as aliases of other words via " { $link POSTPONE: ALIAS: } " or " { $link define-alias } "." } ;

HELP: define-alias
{ $values { "new" word } { "old" word } }
{ $description "Defines " { $snippet "new" } " as an inline alias word that calls " { $snippet "old" } " with the same stack effect. If " { $snippet "old" } " is a parsing word, " { $snippet "new" } " is marked as a parsing word as well." } ;
