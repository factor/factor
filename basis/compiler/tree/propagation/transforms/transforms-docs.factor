USING: help.markup help.syntax ;
IN: compiler.tree.propagation.transforms

HELP: one-mod-custom-inlining
{ $values { "inputs" "SSA inputs" } { "quot/f" "an expansion or f" } }
{ $description "Specializes integer remainder with numerator one. Divisors one and minus one yield zero, and other nonzero integer divisors yield one. A zero divisor uses the quotient/remainder operation to preserve platform-specific division-by-zero behavior." } ;

ARTICLE: "compiler.tree.propagation.transforms" "Type-propagation custom inlining transforms"
"The " { $vocab-link "compiler.tree.propagation.transforms" } " vocabulary defines custom inlining and specialization transforms triggered during compiler tree IR type propagation."
{ $subsections
    one-mod-custom-inlining
} ;

ABOUT: "compiler.tree.propagation.transforms"
