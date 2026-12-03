USING: assocs classes classes.algebra combinators effects
generic.hook generic.math generic.single generic.standard
help.markup help.syntax kernel math quotations sequences strings
words ;
IN: generic

ARTICLE: "method-order" "Method precedence"
"Conceptually, method dispatch is implemented by testing the object against the predicate word for every class, in linear order (" { $link "class-linearization" } ")."
$nl
"Here is an example:"
{ $code
    "GENERIC: explain ( object -- )"
    "M: object explain drop \"an object\" print ;"
    "M: generic explain drop \"a generic word\" print ;"
    "M: class explain drop \"a class word\" print ;"
}
"The linear order is the following, from least-specific to most-specific:"
{ $code "{ object generic class }" }
"Neither " { $link class } " nor " { $link generic } " are subclasses of each other, and their intersection is non-empty. Calling " { $snippet "explain" } " with a word on the stack that is both a class and a generic word will print " { $snippet "a class word" } " because " { $link class } " is more specific than " { $link generic } " in the class linearization order. (One example of a word which is both a class and a generic word is the class of classes, " { $link class } ", which is also a word to get the class of an object.)"
$nl
"The " { $link dispatch-order } " word can be useful to clarify method dispatch order:"
{ $subsections dispatch-order } ;

ARTICLE: "generic-introspection" "Generic word introspection"
"In most cases, generic words and methods are defined at parse time with " { $link POSTPONE: GENERIC: } " (or some other parsing word) and " { $link POSTPONE: M: } "."
$nl
"Sometimes, generic words need to be inspected or defined at run time; words for performing these tasks are found in the " { $vocab-link "generic" } " vocabulary."
$nl
"The set of generic words is a class which implements the " { $link "definition-protocol" } ":"
{ $subsections
    generic
    generic?
    method
    default-method
}
"New generic words can be defined:"
{ $subsections
    define-generic
    define-simple-generic
}
"Methods can be added to existing generic words:"
{ $subsections
    create-method
    check-method
    check-method-error
}
"Method definitions can be looked up:"
{ $subsections
    lookup-method
    ?lookup-method
    method-lookup-failed
    method-classes
    nearest-class
    method-for-class
}
"Finding the most specific method for an object:"
{ $subsections effective-method }
"A generic word contains methods; the list of methods specializing on a class can also be obtained:"
{ $subsections implementors }
"Low-level words for rebuilding generic words and managing methods:"
{ $subsections
    make-generic
    remake-generic
    remake-generics
    update-generic
    with-methods
    <method>
    method-word-name
    method-word-props
    implementor-classes
    with-implementors
    reveal-method
    <default-method>
    define-default-method
}
"Methods may be pushed on the stack with a literal syntax:"
{ $subsections POSTPONE: M\ }
{ $see-also "see" } ;

ARTICLE: "method-combination" "Custom method combination"
"Abstractly, a generic word can be thought of as a big chain of type conditional tests applied to the top of the stack, with methods as the bodies of each test. The " { $emphasis "method combination" } " is this control flow glue between the set of methods, and several aspects of it can be customized:"
{ $list
    "which stack item(s) the generic word dispatches upon,"
    "which methods out of the set of applicable methods are called"
}
"A table of built-in method combination defining words, and the method combinations themselves:"
{ $table
    { { $link POSTPONE: GENERIC: } { $link standard-combination } }
    { { $link POSTPONE: GENERIC#: } { $link standard-combination } }
    { { $link POSTPONE: HOOK: } { $link hook-combination } }
    { { $link POSTPONE: MATH: } { $link math-combination } }
}
"Developing a custom method combination requires that a parsing word calling " { $link define-generic } " be defined; additionally, it is a good idea to implement the " { $link "definition-protocol" } " on the class of words having this method combination, to properly support developer tools."
$nl
"Method combination protocol words:"
{ $subsections
    perform-combination
    make-default-method
    check-combination-effect
    make-consult-quot
}
{ $see-also "generic-introspection" } ;

ARTICLE: "call-next-method" "Calling less-specific methods"
"If a generic word is called with an object and multiple methods specialize on classes that this object is an instance of, usually the most specific method is called (" { $link "method-order" } ")."
$nl
"Less-specific methods can be called directly:"
{ $subsections POSTPONE: call-next-method }
"A lower-level word which the above expands into:"
{ $subsections (call-next-method) }
"To look up the next applicable method reflectively:"
{ $subsections
    next-method
    next-method-class
    next-method-quot
    next-method-quot*
}
"Errors thrown by improper calls to " { $link POSTPONE: call-next-method } ":"
{ $subsections
    inconsistent-next-method
    no-next-method
} ;

ARTICLE: "generic" "Generic words and methods"
"A " { $emphasis "generic word" } " is composed of zero or more " { $emphasis "methods" } " together with a " { $emphasis "method combination" } ". A method " { $emphasis "specializes" } " on a class; when a generic word is executed, the method combination chooses the most appropriate method and calls its definition."
$nl
"A generic word behaves roughly like a long series of class predicate conditionals in a " { $link cond } " form, however methods can be defined in independent source files, reducing coupling and increasing extensibility. The method combination determines which object the generic word will " { $emphasis "dispatch" } " on; this could be the top of the stack, or some other value."
$nl
"Generic words which dispatch on the object at the top of the stack:"
{ $subsections POSTPONE: GENERIC: }
"A method combination which dispatches on a specified stack position:"
{ $subsections POSTPONE: GENERIC#: }
"A method combination which dispatches on the value of a variable at the time the generic word is called:"
{ $subsections POSTPONE: HOOK: }
"A method combination which dispatches on a pair of stack values, which must be numbers, and upgrades both to the same type of number:"
{ $subsections POSTPONE: MATH: }
"Method definition:"
{ $subsections POSTPONE: M: }
"Generic words must declare their stack effect in order to compile. See " { $link "effects" } "."
{ $subsections
    "method-order"
    "call-next-method"
    "method-combination"
    "generic-introspection"
}
"Generic words specialize behavior based on the class of an object; sometimes behavior needs to be specialized on the object's " { $emphasis "structure" } "; this is known as " { $emphasis "pattern matching" } " and is implemented in the " { $vocab-link "match" } " vocabulary." ;

ABOUT: "generic"

HELP: generic
{ $class-description "The class of generic words, documented in " { $link "generic" } "." } ;

{ generic define-generic define-simple-generic POSTPONE: GENERIC: POSTPONE: GENERIC#: POSTPONE: MATH: POSTPONE: HOOK: } related-words

HELP: make-generic
{ $values { "word" generic } }
{ $description "Regenerates the definition of a generic word by applying the method combination to the set of defined methods." }
$low-level-note ;

HELP: define-generic
{ $values { "word" word } { "combination" "a method combination" } { "effect" effect } }
{ $description "Defines a generic word. A method combination is an object which responds to the " { $link perform-combination } " generic word." }
{ $contract "The method combination quotation is called each time the generic word has to be updated (for example, when a method is added), and thus must be side-effect free." } ;

HELP: M\
{ $syntax "M\\ class generic" }
{ $description "Pushes a method on the stack." }
{ $examples { $code "M\\ fixnum + see" } { $code "USING: ui.gadgets.editors ui.render ;" "M\\ editor draw-gadget* edit" } } ;

HELP: method
{ $class-description "The class of method bodies, which are words with special word properties set." } ;

HELP: lookup-method
{ $values { "class" class } { "generic" generic } { "method" method } }
{ $description "Looks up a method definition." }
{ $errors "Throws an error if the method does not exist." } ;

HELP: ?lookup-method
{ $values { "class" class } { "generic" generic } { "method/f" { $maybe method } } }
{ $description "Looks up a method definition." } ;

{ lookup-method ?lookup-method create-method POSTPONE: M: } related-words

HELP: <method>
{ $values { "class" class } { "generic" generic } { "method" "a new method definition" } }
{ $description "Creates a new method." } ;

HELP: dispatch-order
{ $values { "generic" generic } { "seq" { $sequence class } } }
{ $description "Outputs a sequence of classes for which methods have been defined on this generic word. The sequence is sorted in method dispatch order." } ;

HELP: check-method
{ $values { "class" class } { "generic" generic } }
{ $description "Asserts that " { $snippet "class" } " is a class word and " { $snippet "generic" } " is a generic word, throwing a " { $link check-method } " error if the assertion fails." }
{ $error-description "Thrown if " { $link POSTPONE: M: } " or " { $link create-method } " is given an invalid class or generic word." } ;

HELP: with-methods
{ $values { "class" class } { "generic" generic } { "quot" { $quotation ( methods -- ) } } }
{ $description "Applies a quotation to the generic word's methods hashtable, and regenerates the generic word's definition when the quotation returns." }
$low-level-note ;

HELP: create-method
{ $values { "class" class } { "generic" generic } { "method" method } }
{ $description "Creates a method or returns an existing one. This is the runtime equivalent of " { $link POSTPONE: M: } "." }
{ $notes "To define a method, pass the output value to " { $link define } "." } ;

{ sort-classes dispatch-order } related-words

HELP: (call-next-method)
{ $values { "method" method } }
{ $description "Low-level word implementing " { $link POSTPONE: call-next-method } ". Locals macro expansion preserves this call so the compiler can track changes to the next applicable method." }
{ $notes
    "The " { $link POSTPONE: call-next-method } " word parses into this word. The following are equivalent:"
    { $code
        "M: class generic call-next-method ;"
        "M: class generic M\\ class generic (call-next-method) ;"
    }
} ;

HELP: no-next-method
{ $error-description "Thrown by " { $link POSTPONE: call-next-method } " if the current method is already the least specific method." }
{ $examples
    "The following code throws this error:"
    { $code
        "GENERIC: error-test ( object -- )"
        ""
        "M: number error-test 3 + call-next-method ;"
        ""
        "M: integer error-test recip call-next-method ;"
        ""
        "123 error-test"
    }
    "This results in the method on " { $link integer } " being called, which then calls the method on " { $link number } ". The latter then calls " { $link POSTPONE: call-next-method } ", however there is no method less specific than the method on " { $link number } " and so an error is thrown."
} ;

HELP: make-consult-quot
{ $values { "consultation" object } { "word" word } { "quot" quotation } { "combination" combination } { "consult-quot" quotation } }
{ $contract "This generic produces the body quotation that will be used to actually effect a method consultation from the " { $vocab-link "delegate" } " vocabulary." }
{ $notes "This is already implemented for " { $snippet "standard-combination" } " and " { $snippet "hook-combination" } ", and thus only needs to be specialized if you are implementing " { $snippet "CONSULT:" } " for a different kind of combination." }
{ $heading "Reasoning" }
"For standard method combinations, this calls the quotation to obtain the consulted object, and then executes the generic word, which naturally dispatches against the object on the stack. This is not sufficient for hook combinations, which must have the generic word executed with a variable bound to the result of the quotation. This generic is what allows for specializing the behavior of the methods that " { $snippet "CONSULT:" } " creates." ;

HELP: perform-combination
{ $values { "word" generic } { "combination" object } }
{ $contract "Generates and defines the dispatch body of the generic word " { $snippet "word" } " according to its method combination " { $snippet "combination" } "." } ;

HELP: make-default-method
{ $values { "generic" generic } { "combination" object } { "method" quotation } }
{ $contract "Outputs a quotation implementing the default method for " { $snippet "generic" } " under " { $snippet "combination" } ", invoked when no more specific method matches." } ;

HELP: check-combination-effect
{ $values { "combination" object } { "effect" effect } }
{ $contract "Validates that a generic word's declared stack effect " { $snippet "effect" } " is compatible with its method combination " { $snippet "combination" } "." } ;

HELP: method-lookup-failed
{ $values { "class" class } { "generic" generic } }
{ $description "Throws a " { $link method-lookup-failed } " error." }
{ $error-description "Thrown by " { $link lookup-method } " when no method specializing on " { $snippet "class" } " is defined on " { $snippet "generic" } "." } ;

HELP: method-classes
{ $values { "generic" generic } { "classes" sequence } }
{ $description "Outputs a sequence of classes for which methods are defined on " { $snippet "generic" } "." } ;

HELP: nearest-class
{ $values { "class" class } { "generic" generic } { "class/f" { $maybe class } } }
{ $description "Outputs the most specific class with a method defined on " { $snippet "generic" } " that is a superclass of " { $snippet "class" } ", or " { $link f } " if none exists or dispatch is ambiguous." } ;

HELP: method-for-class
{ $values { "class" class } { "generic" generic } { "method/f" { $maybe method } } }
{ $description "Outputs the most specific method on " { $snippet "generic" } " applicable to " { $snippet "class" } ", or " { $link f } " if none exists." } ;

HELP: effective-method
{ $values { "generic" generic } { "method" method } }
{ $contract "Inspects the current stack or dynamic variables without modifying them and outputs the " { $link method } " that would execute if " { $snippet "generic" } " were called." } ;

HELP: next-method-class
{ $values { "class" class } { "generic" generic } { "class/f" { $maybe class } } }
{ $description "Outputs the most specific class strictly less specific than " { $snippet "class" } " that defines a method on " { $snippet "generic" } ", or " { $link f } " if none exists." } ;

HELP: next-method
{ $values { "class" class } { "generic" generic } { "method/f" { $maybe method } } }
{ $description "Outputs the next less-specific method after " { $snippet "class" } " on " { $snippet "generic" } ", or " { $link f } " if none exists." } ;

HELP: next-method-quot*
{ $values { "class" class } { "generic" generic } { "combination" object } { "quot" { $maybe quotation } } }
{ $contract "Outputs a quotation that invokes the next less-specific method after " { $snippet "class" } " on " { $snippet "generic" } " under " { $snippet "combination" } ", or " { $link f } " if there is no next method." } ;

HELP: next-method-quot
{ $values { "method" method } { "quot" { $maybe quotation } } }
{ $description "Outputs the cached quotation for invoking the next less-specific method from " { $snippet "method" } ", or " { $link f } " if none exists." } ;

HELP: check-method-error
{ $values { "class" object } { "generic" object } }
{ $description "Throws a " { $link check-method-error } " error." }
{ $error-description "Thrown by " { $link check-method } " when " { $snippet "class" } " is not a classoid or " { $snippet "generic" } " is not a generic word." } ;

HELP: remake-generic
{ $values { "generic" generic } }
{ $description "Marks " { $snippet "generic" } " as outdated so its definition will be rebuilt by " { $link remake-generics } " at the end of the current compilation unit." }
$low-level-note ;

HELP: remake-generics
{ $description "Rebuilds the definitions of all outdated generic words recorded by " { $link remake-generic } " using " { $link make-generic } "." }
$low-level-note ;

HELP: update-generic
{ $values { "class" class } { "generic" generic } }
{ $contract "Called when a method specializing on " { $snippet "class" } " is added to or removed from " { $snippet "generic" } " to mark affected generic words for rebuilding." }
$low-level-note ;

HELP: method-word-name
{ $values { "class" class } { "generic" generic } { "string" string } }
{ $description "Constructs the internal word name string for a method specializing on " { $snippet "class" } " for " { $snippet "generic" } "." }
$low-level-note ;

HELP: method-word-props
{ $values { "class" class } { "generic" generic } { "assoc" assoc } }
{ $description "Constructs the initial word properties hashtable for a method word, storing its " { $snippet "\"method-class\"" } " and " { $snippet "\"method-generic\"" } "." }
$low-level-note ;

HELP: implementor-classes
{ $values { "obj" "a class or classoid" } { "class" sequence } }
{ $contract "Outputs a sequence of classes whose implementor sets should record methods specializing on " { $snippet "obj" } "." }
$low-level-note ;

HELP: with-implementors
{ $values { "class" class } { "generic" generic } { "quot" quotation } }
{ $description "Looks up the implementor sets for all " { $link implementor-classes } " of " { $snippet "class" } " and calls " { $snippet "quot" } " with " { $snippet "generic" } " and that sequence of sets." }
$low-level-note ;

HELP: reveal-method
{ $values { "method" method } { "classes" class } { "generic" generic } }
{ $description "Registers " { $snippet "method" } " in the implementor map for " { $snippet "classes" } " and in " { $snippet "generic" } "'s methods table." }
$low-level-note ;

HELP: default-method
{ $class-description "The class of default method words automatically created for generic words to handle dispatch when no user-defined method applies." } ;

HELP: <default-method>
{ $values { "generic" generic } { "combination" object } { "method" default-method } }
{ $description "Creates and defines a " { $link default-method } " word on " { $link object } " for " { $snippet "generic" } " using " { $link make-default-method } "." }
$low-level-note ;

HELP: define-default-method
{ $values { "generic" generic } { "combination" object } }
{ $description "Creates a default method for " { $snippet "generic" } " via " { $link <default-method> } " and stores it in its " { $snippet "\"default-method\"" } " word property." }
$low-level-note ;
