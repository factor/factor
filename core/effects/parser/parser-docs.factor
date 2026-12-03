USING: arrays effects help.markup help.syntax kernel quotations
sequences strings words ;
IN: effects.parser

ARTICLE: "effects.parser" "Stack effect parser"
"The " { $vocab-link "effects.parser" } " vocabulary implements parsing of stack effect declarations and colon word definition headers."
$nl
"Parsing stack effects:"
{ $subsections
    parse-effect
    scan-effect
    parse-effect-tokens
    parse-effect-token
    parse-call-paren
    effect-var
}
"Parsing colon definitions and preventing nested definitions:"
{ $subsections
    (:)
    with-definition
    set-in-definition
    unset-in-definition
    in-definition
}
"Stack effect and definition parse errors:"
{ $subsections
    bad-effect
    invalid-row-variable
    row-variable-can't-have-type
    stack-effect-omits-dashes
    can't-nest-definitions
} ;

ABOUT: "effects.parser"

HELP: bad-effect
{ $description "Throws a " { $link bad-effect } " error." }
{ $error-description "Thrown when parsing a stack effect declaration encounters an unexpected token such as " { $snippet "(" } ", " { $snippet "--" } ", or end of input." } ;

HELP: invalid-row-variable
{ $description "Throws an " { $link invalid-row-variable } " error." }
{ $error-description "Thrown when a row variable (a token beginning with " { $snippet ".." } ") appears in a stack effect declaration anywhere other than as the first input or first output." } ;

HELP: row-variable-can't-have-type
{ $description "Throws a " { $link row-variable-can't-have-type } " error." }
{ $error-description "Thrown when a row variable in a stack effect declaration has a type or nested stack effect annotation (ending in " { $snippet ":" } ")." } ;

HELP: stack-effect-omits-dashes
{ $description "Throws a " { $link stack-effect-omits-dashes } " error." }
{ $error-description "Thrown when a stack effect declaration closes with " { $snippet ")" } " without a " { $snippet "--" } " separator." } ;

HELP: effect-var
{ $var-description "Symbol reserved for stack effect row variable parsing." } ;

HELP: parse-effect-token
{ $values { "first?" boolean } { "var" { $maybe string } } { "end" string } { "more?" boolean } }
{ $description "Scans and parses a single token of a stack effect declaration up to the terminating token " { $snippet "end" } ". " { $snippet "first?" } " indicates whether a row variable is permitted at the current position. Outputs the updated row variable " { $snippet "var" } " and a boolean " { $snippet "more?" } " indicating whether parsing should continue." }
$parsing-note ;

HELP: parse-effect-tokens
{ $values { "end" string } { "var" { $maybe string } } { "tokens" array } }
{ $description "Parses tokens from a stack effect declaration until " { $snippet "end" } " is reached, outputting the optional row variable name " { $snippet "var" } " and an array of parsed " { $snippet "tokens" } "." }
$parsing-note ;

HELP: parse-effect
{ $values { "end" string } { "effect" "an instance of " { $link effect } } }
{ $description "Parses a stack effect from the current input line." }
{ $examples "This word is used by " { $link POSTPONE: ( } " to parse stack effect declarations." }
$parsing-note ;

HELP: scan-effect
{ $values { "effect" effect } }
{ $description "Expects an opening " { $snippet "(" } " token and parses a stack effect declaration terminated by " { $snippet ")" } "." }
$parsing-note ;

HELP: parse-call-paren
{ $values { "accum" sequence } { "word" word } }
{ $description "Parses a stack effect declaration terminated by " { $snippet ")" } " and appends a two-element array containing the effect and " { $snippet "word" } " to " { $snippet "accum" } "." }
$parsing-note ;

HELP: in-definition
{ $values { "value" "a hash set" } }
{ $description "A constant hash set tracking vocabularies currently inside a word definition, used to detect nested definitions." } ;

HELP: can't-nest-definitions
{ $values { "word" { $maybe word } } }
{ $description "Throws a " { $link can't-nest-definitions } " error." }
{ $error-description "Thrown when a word definition begins inside another incomplete word definition in the same vocabulary." } ;

HELP: set-in-definition
{ $description "Records the current vocabulary in " { $link in-definition } ", throwing a " { $link can't-nest-definitions } " error if a definition is already in progress." } ;

HELP: unset-in-definition
{ $description "Removes the current vocabulary from " { $link in-definition } " upon completing a word definition." } ;

HELP: with-definition
{ $values { "quot" quotation } }
{ $description "Marks the current vocabulary as being inside a word definition with " { $link set-in-definition } ", calls " { $snippet "quot" } ", and ensures " { $link unset-in-definition } " is called when done." } ;

HELP: (:)
{ $values { "word" word } { "def" quotation } { "effect" effect } }
{ $description "Parses a colon definition by scanning the new word name, scanning its stack effect declaration, and parsing its body quotation inside " { $link with-definition } "." }
$parsing-note ;
