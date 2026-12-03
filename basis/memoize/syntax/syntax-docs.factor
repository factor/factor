
USING: help.markup help.syntax memoize.syntax ;
IN: memoize.syntax

HELP: MEMO[
{ $syntax "MEMO[ elements... ]" }
{ $description "Defines the given literal quotation as one which memoizes its outputs given a particular input." } ;

HELP: IDENTITY-MEMO[
{ $syntax "IDENTITY-MEMO[ elements... ]" }
{ $description "Defines the given literal quotation as one which memoizes its outputs given a particular input which is identical to another input." } ;

ARTICLE: "memoize.syntax" "Memoized quotation literal syntax"
"The " { $vocab-link "memoize.syntax" } " vocabulary provides the MEMO[ and IDENTITY-MEMO[ parsing words for creating anonymous memoized quotations." ;

ABOUT: "memoize.syntax"
