USING: help.markup help.syntax sequences ;
IN: sorting.extras

HELP: map-sort
{ $values { "seq" sequence } { "quot" { $quotation ( ... elt -- ... key ) } } { "sortedseq" "a new sorted sequence" } }
{ $description "Sort the elements of " { $snippet "seq" } " a sequence using " { $snippet "quot" } " as a key function." } ;

HELP: compare-with
{ $values { "quots" { $sequence { $quotation ( obj -- key ) } } } }
{ $description "Generate a chained comparator using the specified " { $snippet "quots" } " sequence of comparators." } ;

ARTICLE: "sorting.extras" "Extended sorting and binary search"
"The " { $vocab-link "sorting.extras" } " vocabulary provides additional sorting and binary search utilities including index sorting, key-mapped sorting, bisection, and sorted insertion." ;

ABOUT: "sorting.extras"
