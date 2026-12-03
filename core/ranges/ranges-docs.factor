USING: arrays help.markup help.syntax math sequences ;
IN: ranges

ARTICLE: "ranges" "Numeric ranges"
"A " { $emphasis "range" } " is a virtual sequence with real number elements "
"ranging from " { $emphasis "a" } " to " { $emphasis "b" } " by " { $emphasis "step" } ". Ascending as well as descending ranges are supported."
$nl
"The class of ranges:"
{ $subsections range }
"Creating ranges with integer end-points. The standard mathematical convention is used, where " { $snippet "(" } " or " { $snippet ")" } " denotes that the end-point itself " { $emphasis "is not" } " part of the range; " { $snippet "[" } " or " { $snippet "]" } " denotes that the end-point " { $emphasis "is" } " part of the range:"
{ $subsections
    [a..b]
    (a..b]
    [a..b)
    (a..b)
    [0..b]
    [1..b]
    [0..b)
    [1..b)
}
"Creating ranges with syntax:"
{ $subsections POSTPONE: ..< POSTPONE: ..= }
"Creating general ranges:"
{ $subsections <range> }
"Ranges are most frequently used with sequence combinators as a means of iterating over integers. For example,"
{ $code "3 10 [a..b] [ sqrt ] map" }
"Computing the factorial of 100 with a descending range:"
{ $code "100 1 [a..b] product" }
"A range can be converted into a concrete sequence using a word such as " { $link >array } ". In most cases this is unnecessary since ranges implement the sequence protocol already. It is necessary if a mutable sequence is needed, for use with words such as " { $link set-nth } " or " { $link map! } "." ;

HELP: range
{ $class-description "An immutable virtual sequence representing an arithmetic progression of numbers, with the following slots:"
    { $slots
        { "from" "the starting number of the range" }
        { "length" "the number of elements in the range" }
        { "step" "the difference between consecutive elements" }
    }
} ;

HELP: <range>
{ $values { "a" number } { "b" number } { "step" number } { "range" range } }
{ $description "Creates a range starting at " { $snippet "a" } ", ending at or before " { $snippet "b" } " (inclusive), with increment " { $snippet "step" } "." } ;

HELP: [a..b]
{ $values { "a" number } { "b" number } { "range" range } }
{ $description "Creates a range from " { $snippet "a" } " to " { $snippet "b" } " inclusive, stepping by 1 if " { $snippet "a <= b" } " or -1 if " { $snippet "a > b" } "." } ;

HELP: (a..b]
{ $values { "a" number } { "b" number } { "range" range } }
{ $description "Creates a range from " { $snippet "a" } " (exclusive) to " { $snippet "b" } " (inclusive), stepping by 1 if " { $snippet "a <= b" } " or -1 if " { $snippet "a > b" } "." } ;

HELP: [a..b)
{ $values { "a" number } { "b" number } { "range" range } }
{ $description "Creates a range from " { $snippet "a" } " (inclusive) to " { $snippet "b" } " (exclusive), stepping by 1 if " { $snippet "a <= b" } " or -1 if " { $snippet "a > b" } "." } ;

HELP: (a..b)
{ $values { "a" number } { "b" number } { "range" range } }
{ $description "Creates a range from " { $snippet "a" } " to " { $snippet "b" } " exclusive of both endpoints, stepping by 1 if " { $snippet "a <= b" } " or -1 if " { $snippet "a > b" } "." } ;

HELP: [0..b]
{ $values { "b" number } { "range" range } }
{ $description "Creates a range from 0 to " { $snippet "b" } " inclusive." } ;

HELP: [1..b]
{ $values { "b" number } { "range" range } }
{ $description "Creates a range from 1 to " { $snippet "b" } " inclusive." } ;

HELP: [0..b)
{ $values { "b" number } { "range" range } }
{ $description "Creates a range from 0 (inclusive) to " { $snippet "b" } " (exclusive)." } ;

HELP: [1..b)
{ $values { "b" number } { "range" range } }
{ $description "Creates a range from 1 (inclusive) to " { $snippet "b" } " (exclusive)." } ;

HELP: ..=
{ $syntax "start ..= end" }
{ $description "Defines a literal " { $link range } " from " { $snippet "start" } " to " { $snippet "end" } " (inclusive) with a step of 1." }
{ $examples
    { $example
        "USING: arrays prettyprint ranges ;"
        "1 ..= 10 >array ."
        "{ 1 2 3 4 5 6 7 8 9 10 }"
    }
}
{ $see-also [a..b] } ;

HELP: ..<
{ $syntax "start ..< end" }
{ $description "Defines a literal " { $link range } " from " { $snippet "start" } " to " { $snippet "end" } " (exclusive) with a step of 1." }
{ $examples
    { $example
        "USING: arrays prettyprint ranges ;"
        "1 ..< 10 >array ."
        "{ 1 2 3 4 5 6 7 8 9 }"
    }
}
{ $see-also [a..b) } ;

ABOUT: "ranges"
