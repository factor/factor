USING: arrays assocs classes help.markup help.syntax kernel
make parser sequences slots strings words ;
IN: classes.tuple.parser

ARTICLE: "classes.tuple.parser" "Tuple parser"
"The " { $vocab-link "classes.tuple.parser" } " vocabulary implements parsing for " { $link POSTPONE: TUPLE: } " class definitions and " { $link POSTPONE: T{ } " tuple literals."
$nl
"Parsing tuple definitions:"
{ $subsections
    parse-tuple-definition
    (parse-tuple-definition)
    parse-tuple-slots
    parse-tuple-slots-delim
    parse-slot-name
    parse-slot-name-delim
    parse-long-slot-name
}
"Validating tuple slot declarations:"
{ $subsections
    slot-names
    shadowed-slots
    check-slot-shadowing
    check-duplicate-slots
    duplicate-slot-names
    invalid-slot-name
}
"Parsing tuple literals:"
{ $subsections
    parse-tuple-literal
    parse-tuple-literal-slots
    parse-slot-values
    (parse-slot-values)
    parse-slot-value
    check-slot-name
    check-slot-exists
    slot-named-checked
    assoc>object
    parsed>object
    literal>object
    boa>object
    bad-literal-tuple
    bad-slot-name
} ;

ABOUT: "classes.tuple.parser"

HELP: slot-names
{ $values { "slots" sequence } { "seq" { $sequence string } } }
{ $description "Extracts the slot name string from each element of " { $snippet "slots" } ", where each element is either a slot name string or a slot specification array whose first element is the slot name." } ;

HELP: shadowed-slots
{ $values { "superclass" class } { "slots" sequence } { "shadowed" { $sequence string } } }
{ $description "Outputs a sequence of slot names in " { $snippet "slots" } " that are already defined on " { $snippet "superclass" } " or one of its superclasses." } ;

HELP: check-slot-shadowing
{ $values { "class" word } { "superclass" class } { "slots" sequence } }
{ $description "Checks whether any slot in " { $snippet "slots" } " shadows a slot inherited from " { $snippet "superclass" } ", emitting a parser note for each shadowed slot." } ;

HELP: duplicate-slot-names
{ $error-description "Thrown when a tuple definition or tuple literal specifies the same slot name more than once." } ;

HELP: check-duplicate-slots
{ $values { "slots" sequence } }
{ $description "Checks " { $snippet "slots" } " for duplicate slot names." }
{ $errors "Throws a " { $link duplicate-slot-names } " error if any slot name appears more than once." } ;

HELP: invalid-slot-name
{ $values { "name" string } }
{ $description "Throws an " { $link invalid-slot-name } " error." }
{ $error-description "Thrown by " { $link POSTPONE: TUPLE: } " and " { $link POSTPONE: ERROR: } " if a suspect token appears as a slot name." }
{ $notes "The suspect tokens are chosen so that the following code raises this parse error, instead of silently creating a tuple with garbage slots:"
    { $code
        "TUPLE: my-mistaken-tuple slot-a slot-b"
        ""
        ": some-word ( a b c -- ) ... ;"
    }
} ;

HELP: parse-long-slot-name
{ $values { "spec" array } }
{ $description "Parses a braced slot specifier after the opening " { $snippet "{" } " token has been consumed, outputting an array containing the slot name followed by parsed slot attributes." } ;

HELP: parse-slot-name-delim
{ $values { "end-delim" string } { "string/f" { $maybe string } } { "?" boolean } }
{ $description "Processes a single token " { $snippet "string/f" } " while parsing tuple slot specifications inside " { $link make } " up to " { $snippet "end-delim" } ". Accumulates the slot name or braced slot specifier and outputs " { $link t } " to continue parsing, or outputs " { $link f } " when " { $snippet "end-delim" } " is reached." }
{ $errors "Throws " { $link invalid-slot-name } " if " { $snippet "string/f" } " is a suspect token." } ;

HELP: parse-tuple-slots-delim
{ $values { "end-delim" string } }
{ $description "Parses tuple slot specifications inside " { $link make } " until the delimiter token " { $snippet "end-delim" } " is encountered." } ;

HELP: parse-slot-name
{ $values { "string/f" { $maybe string } } { "?" boolean } }
{ $description "Processes a single slot token " { $snippet "string/f" } " using " { $snippet "\";\"" } " as the terminating delimiter via " { $link parse-slot-name-delim } "." } ;

HELP: parse-tuple-slots
{ $description "Parses tuple slot specifications inside " { $link make } " until a " { $snippet "\";\"" } " token is encountered." } ;

HELP: (parse-tuple-definition)
{ $values { "word" word } { "class" word } { "superclass" class } { "slots" { $maybe sequence } } }
{ $description "Parses the optional superclass and slot specifications of a tuple definition for " { $snippet "word" } ", validating against duplicate slot names and noting any shadowed superclass slots." } ;

HELP: parse-tuple-definition
{ $values { "class" word } { "superclass" class } { "slots" { $maybe sequence } } }
{ $description "Scans a new class name and parses its optional superclass and slot specifications up to " { $snippet "\";\"" } "." } ;

HELP: bad-literal-tuple
{ $error-description "Thrown when a " { $link POSTPONE: T{ } " tuple literal has malformed syntax." } ;

HELP: bad-slot-name
{ $error-description "Thrown when a " { $link POSTPONE: T{ } " tuple literal refers to a slot name that does not exist on the tuple class." } ;

HELP: check-slot-name
{ $values { "class" class } { "slots" { $sequence slot-spec } } { "name" string } }
{ $description "Verifies that a slot named " { $snippet "name" } " exists in " { $snippet "slots" } ", leaving " { $snippet "name" } " on the stack if found." }
{ $errors "Throws a " { $link bad-slot-name } " error if no slot named " { $snippet "name" } " exists in " { $snippet "slots" } "." } ;

HELP: parse-slot-value
{ $values { "class" class } { "slots" { $sequence slot-spec } } }
{ $description "Parses a single " { $snippet "{ name value }" } " pair in an associative tuple literal after the opening " { $snippet "{" } " has been consumed, validates the slot name, and accumulates the pair using " { $link make } "." }
{ $errors "Throws " { $link bad-slot-name } " if the slot does not exist, or " { $link bad-literal-tuple } " if the closing " { $snippet "}" } " is missing." } ;

HELP: (parse-slot-values)
{ $values { "class" class } { "slots" { $sequence slot-spec } } }
{ $description "Recursively parses " { $snippet "{ name value }" } " pairs in an associative " { $link POSTPONE: T{ } " tuple literal until the closing " { $snippet "}" } " is reached, accumulating pairs using " { $link make } "." }
{ $errors "Throws " { $link bad-literal-tuple } " if an unexpected token is encountered." } ;

HELP: parse-slot-values
{ $values { "class" class } { "slots" { $sequence slot-spec } } { "values" array } }
{ $description "Parses all " { $snippet "{ name value }" } " pairs of an associative " { $link POSTPONE: T{ } " tuple literal into an array of pairs and validates that no slot name is duplicated." }
{ $errors "Throws " { $link duplicate-slot-names } ", " { $link bad-slot-name } ", or " { $link bad-literal-tuple } " on invalid input." } ;

HELP: boa>object
{ $values { "class" class } { "slots" sequence } { "tuple" object } }
{ $description "Constructs an instance of " { $snippet "class" } " from a sequence of positional slot values." } ;

HELP: literal>object
{ $values { "class" class } { "slots" sequence } { "parser" object } { "object" object } }
{ $description "Generic hook invoked when constructing a parsed literal tuple for " { $snippet "class" } " with positional " { $snippet "slots" } " under the active quotation " { $snippet "parser" } ". The default method delegates to " { $link boa>object } "." } ;

HELP: parsed>object
{ $values { "class" class } { "slots" sequence } { "object" object } }
{ $description "Constructs an object from a parsed tuple literal's " { $snippet "class" } " and positional " { $snippet "slots" } " by calling " { $link literal>object } " with the current " { $link quotation-parser } "." } ;

HELP: check-slot-exists
{ $values
    { "class" class }
    { "initials" assoc }
    { "slot-spec/f" object }
    { "index/f" object }
    { "name" string }
    { "slot-spec" object }
    { "index" object }
}
{ $description "Checks that a slot lookup for " { $snippet "name" } " on " { $snippet "class" } " succeeded, dropping " { $snippet "name" } " if found." }
{ $errors "Throws a " { $link bad-slot-name } " error if the slot lookup returned " { $link f } "." } ;

HELP: slot-named-checked
{ $values { "class" class } { "initials" assoc } { "name" string } { "slots" { $sequence slot-spec } } { "slot-spec" object } }
{ $description "Looks up the slot named " { $snippet "name" } " in " { $snippet "slots" } " for " { $snippet "class" } ", outputting its slot index." }
{ $errors "Throws a " { $link bad-slot-name } " error if no slot named " { $snippet "name" } " exists." } ;

HELP: assoc>object
{ $values { "class" class } { "slots" { $sequence slot-spec } } { "values" assoc } { "tuple" object } }
{ $description "Constructs an instance of " { $snippet "class" } " from its slot specifications " { $snippet "slots" } " and an association " { $snippet "values" } " mapping slot names to values, filling unspecified slots with their initial values." } ;

HELP: parse-tuple-literal-slots
{ $values { "class" class } { "slots" { $sequence slot-spec } } { "tuple" object } }
{ $description "Parses the body of a " { $link POSTPONE: T{ } " tuple literal after the class word has been scanned, supporting positional (" { $snippet "f ... }" } "), associative (" { $snippet "{ slot value } ... }" } "), and empty (" { $snippet "}" } ") forms." }
{ $errors "Throws " { $link bad-literal-tuple } " if the literal syntax is invalid." } ;

HELP: parse-tuple-literal
{ $values { "tuple" object } }
{ $description "Parses a " { $link POSTPONE: T{ } " tuple literal after the " { $snippet "T{" } " token and outputs the constructed tuple." } ;
