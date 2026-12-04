USING: help help.markup help.syntax kernel math ;
IN: shuffle

M: shuffle-word word-help* drop { $shuffle } ;

HELP: nreverse
{ $values { "n" integer } }
{ $description "Reverses the order of the top " { $snippet "n" } " stack elements." }
{ $examples
  { $example
    "USING: arrays shuffle prettyprint ;"
    "10 20 30 40 4 nreverse 4array ."
    "{ 40 30 20 10 }"
  }
} ;

ARTICLE: "shuffle" "Declarative stack shuffle words"
"The " { $vocab-link "shuffle" } " vocabulary provides additional stack shuffling syntax and macros that generate stack permutations directly from declared stack effects." ;

ABOUT: "shuffle"
