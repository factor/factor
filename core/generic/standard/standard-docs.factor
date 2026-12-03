USING: arrays effects generic generic.single help.markup
help.syntax kernel math quotations words ;
IN: generic.standard

ARTICLE: "generic.standard" "Standard method combination"
"The " { $vocab-link "generic.standard" } " vocabulary implements standard single-dispatch method combinations dispatching on a stack position, as used by " { $link POSTPONE: GENERIC: } " and " { $link POSTPONE: GENERIC#: } "."
$nl
"Classes and constructors:"
{ $subsections
    standard-combination
    <standard-combination>
    simple-combination
    standard-generic
    simple-generic
    define-simple-generic
    bad-dispatch-position
}
"Low-level dispatch and caching helpers:"
{ $subsections
    (picker)
    inline-cache-quot
    make-empty-cache
} ;

ABOUT: "generic.standard"

HELP: bad-dispatch-position
{ $values { "#" object } }
{ $description "Throws a " { $link bad-dispatch-position } " error." }
{ $error-description "Thrown when a " { $link standard-combination } " is given a dispatch position " { $snippet "#" } " that is not a non-negative integer, or exceeds the number of inputs in a generic word's stack effect." } ;

HELP: standard-combination
{ $class-description
    "Performs standard method combination."
    $nl
    "Generic words using the standard method combination dispatch on the class of the object at the given stack position, where 0 is the top of the stack, 1 is the object underneath, and 2 is the next one under that. A " { $link no-method } " error is thrown if no suitable method is defined on the class."
}
{ $slots
    { "#" "the zero-based stack position to dispatch on" }
}
{ $examples
    "A generic word for append strings and characters to a sequence, dispatching on the object underneath the top of the stack:"
    { $code
        "GENERIC#: build-string 1 ( elt str -- )"
        "M: string build-string swap push-all ;"
        "M: integer build-string push ;"
    }
} ;

HELP: <standard-combination>
{ $values { "#" integer } { "standard-combination" standard-combination } }
{ $description "Constructs a " { $link standard-combination } " that dispatches on stack position " { $snippet "#" } ", where 0 is the top of the stack." }
{ $errors "Throws a " { $link bad-dispatch-position } " error if " { $snippet "#" } " is not a non-negative integer." } ;

HELP: standard-generic
{ $class-description "The class of generic words using " { $link standard-combination } "." } ;

HELP: simple-generic
{ $class-description "The class of " { $link standard-generic } " words with a dispatch position of 0, defined with " { $link POSTPONE: GENERIC: } "." } ;

HELP: simple-combination
{ $values { "value" standard-combination } }
{ $description "A constant " { $link standard-combination } " with a dispatch position of 0 (the top of the stack)." } ;

HELP: define-simple-generic
{ $values { "word" word } { "effect" effect } }
{ $description "Defines a generic word with the " { $link standard-combination } " method combination and a dispatch position of 0." } ;

HELP: (picker)
{ $values { "n" integer } { "quot" quotation } }
{ $description "Outputs a quotation that copies the " { $snippet "n" } "th item from the top of the data stack (0-indexed) onto the top of the stack." }
$low-level-note ;

HELP: inline-cache-quot
{ $values { "word" generic } { "methods" array } { "miss-word" word } { "quot" quotation } }
{ $description "Constructs an inline cache dispatch quotation for the generic word " { $snippet "word" } " using its compiled decision tree " { $snippet "methods" } " and cache miss handler " { $snippet "miss-word" } "." }
$low-level-note ;

HELP: make-empty-cache
{ $values { "array" array } }
{ $description "Allocates a new empty megamorphic cache array filled with " { $link f } "." }
$low-level-note ;
