USING: help.markup help.syntax math ;
IN: math.primes.lists

HELP: lprimes
{ $values { "list" "a lazy list" } }
{ $description "Return a sorted list containing all the prime numbers." } ;

HELP: lprimes-from
{ $values { "n" integer } { "list" "a lazy list" } }
{ $description "Return a sorted list containing all the prime numbers greater or equal to " { $snippet "n" } "." } ;

ARTICLE: "math.primes.lists" "Lazy prime number streams"
"The " { $vocab-link "math.primes.lists" } " vocabulary provides infinite lazy lists of prime numbers starting from two or from a specified lower bound." ;

ABOUT: "math.primes.lists"
