USING: arrays assocs classes generic help.markup help.syntax
kernel math math.parser quotations sequences words ;
IN: generic.single

ARTICLE: "generic.single" "Single-dispatch method combinations"
"The " { $vocab-link "generic.single" } " vocabulary implements the shared infrastructure for single-dispatch method combinations (such as " { $vocab-link "generic.standard" } " and " { $vocab-link "generic.hook" } "), including decision tree construction, tuple echelon dispatch, predicate engines, and inline/megamorphic caching."
$nl
"Classes and combination protocol:"
{ $subsections
    single-combination
    single-generic
    dispatch#
    picker
    inline-cache-quots
    mega-cache-quot
    define-inline-cache-quot
    method-for-object
    with-combination
}
"Errors:"
{ $subsections
    no-method
    inconsistent-next-method
    unreachable
}
"Dispatch compilation variables:"
{ $subsections
    assumed
    default
    generic-word
    combination
    predicate-engines
}
"Dispatch engine types and constructors:"
{ $subsections
    predicate-engine
    <predicate-engine>
    echelon-dispatch-engine
    <echelon-dispatch-engine>
    tuple-dispatch-engine
    <tuple-dispatch-engine>
    tag-dispatch-engine
    <tag-dispatch-engine>
    predicate-engine-word
    <predicate-engine-word>
    <engine>
}
"Decision tree construction and compilation:"
{ $subsections
    build-decision-tree
    find-default
    push-method
    flatten-method
    flatten-methods
    split-methods
    convert-methods
    push-echelon
    echelon-sort
    copy-superclass-methods
    copy-superclasses-methods
    convert-tuple-inheritance
    convert-tuple-methods
    compile-engine
    compile-engines
    compile-engines*
    direct-dispatch-table
    tag-number
    build-fast-hash
    sort-methods
    quote-methods
    find-predicate-engine
    next-predicate-engine
    methods-with-default
    keep-going?
    prune-redundant-predicates
    class-predicates
    define-predicate-engine
    compile-predicate-engine
} ;

ABOUT: "generic.single"

HELP: no-method
{ $values { "object" object } { "generic" "a generic word" } }
{ $description "Throws a " { $link no-method } " error." }
{ $error-description "Thrown by the " { $snippet "generic" } " word to indicate it does not have a method for the class of " { $snippet "object" } "." } ;

HELP: inconsistent-next-method
{ $error-description "Thrown by " { $link POSTPONE: call-next-method } " if the values on the stack are not compatible with the current method." }
{ $examples
    "The following code throws this error:"
    { $code
        "GENERIC: error-test ( object -- )"
        ""
        "M: string error-test print ;"
        ""
        "M: integer error-test number>string call-next-method ;"
        ""
        "123 error-test"
    }
    "This results in the method on " { $link integer } " being called, which then passes a string to " { $link POSTPONE: call-next-method } ". However, this fails because the string is not compatible with the current method."
    $nl
    "This usually indicates programmer error; if the intention above was to call the string method on the result of " { $link number>string } ", the code should be rewritten as follows:"
    { $code "M: integer error-test number>string error-test ;" }
} ;

HELP: single-combination
{ $class-description "Base tuple class for single-dispatch method combinations." } ;

HELP: single-generic
{ $class-description "The class of generic words using a " { $link single-combination } "." } ;

HELP: dispatch#
{ $values { "word" "a generic word or method combination" } { "n" integer } }
{ $contract "Outputs the zero-based stack position dispatched on by " { $snippet "word" } "." } ;

HELP: assumed
{ $var-description "Holds the class known to hold on the current dispatch branch while compiling a dispatch engine." } ;

HELP: default
{ $var-description "Holds the fallback method word used when compiling a dispatch engine." } ;

HELP: generic-word
{ $var-description "Holds the generic word currently being compiled by " { $link perform-combination } "." } ;

HELP: combination
{ $var-description "Holds the active " { $link single-combination } " while generating dispatch code for a generic word." } ;

HELP: with-combination
{ $values { "combination" single-combination } { "quot" quotation } }
{ $description "Calls " { $snippet "quot" } " with " { $link combination } " bound to " { $snippet "combination" } "." } ;

HELP: picker
{ $values { "quot" quotation } }
{ $contract "Outputs a quotation that pushes the object to dispatch on for the active " { $link combination } "." } ;

HELP: method-for-object
{ $values { "obj" object } { "word" generic } { "method" method } }
{ $description "Outputs the most specific method on " { $snippet "word" } " applicable to " { $snippet "obj" } ", or " { $snippet "word" } "'s default method if none applies." } ;

HELP: find-default
{ $values { "methods" assoc } { "default" word } }
{ $description "Removes and outputs the " { $link object } " method from " { $snippet "methods" } " if present, or outputs the current " { $link generic-word } "'s default method otherwise." }
$low-level-note ;

HELP: predicate-engine
{ $class-description "A dispatch engine representing a chain of class predicate checks for methods specializing on subclasses of a base class." }
{ $slots
    { "class" "the base class for this engine" }
    { "methods" "an assoc mapping classes to method words" }
} ;

HELP: <predicate-engine>
{ $values { "class" class } { "methods" assoc } { "predicate-engine" predicate-engine } }
{ $description "Constructs a new " { $link predicate-engine } " for " { $snippet "class" } " and " { $snippet "methods" } "." }
$low-level-note ;

HELP: push-method
{ $values { "method" method } { "class" class } { "atomic" class } { "assoc" assoc } }
{ $description "Records " { $snippet "method" } " under " { $snippet "class" } " in the " { $link predicate-engine } " stored at " { $snippet "atomic" } " in " { $snippet "assoc" } ", creating the engine if needed." }
$low-level-note ;

HELP: flatten-method
{ $values { "method" method } { "class" class } { "assoc" assoc } }
{ $description "Flattens " { $snippet "class" } " into its atomic classes and inserts " { $snippet "method" } " into " { $snippet "assoc" } " for each atomic class." }
$low-level-note ;

HELP: flatten-methods
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Flattens a class-to-method table " { $snippet "assoc" } " into an assoc mapping atomic classes to " { $link predicate-engine } " instances." }
$low-level-note ;

HELP: split-methods
{ $values { "assoc" assoc } { "class" class } { "first" assoc } { "second" assoc } }
{ $description "Partitions " { $snippet "assoc" } " into " { $snippet "first" } " (entries whose key classes are not subclasses of " { $snippet "class" } ") and " { $snippet "second" } " (entries whose key classes are subclasses of " { $snippet "class" } ")." }
$low-level-note ;

HELP: convert-methods
{ $values { "assoc" assoc } { "class" class } { "word" word } { "assoc'" assoc } }
{ $description "Splits out entries in " { $snippet "assoc" } " whose keys are subclasses of " { $snippet "class" } ", converts them by executing " { $snippet "word" } ", and stores the result under " { $snippet "class" } " if non-empty." }
$low-level-note ;

HELP: echelon-dispatch-engine
{ $class-description "A dispatch engine handling tuple classes at a given inheritance depth (echelon)." }
{ $slots
    { "n" "the tuple superclass depth (echelon index)" }
    { "methods" "an assoc mapping tuple classes to dispatch engines" }
} ;

HELP: <echelon-dispatch-engine>
{ $values { "n" integer } { "methods" assoc } { "echelon-dispatch-engine" echelon-dispatch-engine } }
{ $description "Constructs a new " { $link echelon-dispatch-engine } " for echelon " { $snippet "n" } " and " { $snippet "methods" } "." }
$low-level-note ;

HELP: tuple-dispatch-engine
{ $class-description "A dispatch engine that groups tuple class methods by inheritance depth into " { $link echelon-dispatch-engine } " instances." }
{ $slots
    { "echelons" "an assoc mapping echelon depths to echelon dispatch engines" }
} ;

HELP: push-echelon
{ $values { "class" class } { "method" object } { "assoc" assoc } }
{ $description "Inserts " { $snippet "class" } " and " { $snippet "method" } " into " { $snippet "assoc" } " under " { $snippet "class" } "'s tuple layout echelon depth." }
$low-level-note ;

HELP: echelon-sort
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Groups an assoc mapping tuple classes to engines into an assoc mapping echelon depths to per-echelon assocs, always ensuring echelon 0 is present." }
$low-level-note ;

HELP: copy-superclass-methods
{ $values { "engine" predicate-engine } { "superclass" class } { "assoc" assoc } }
{ $description "Merges any methods defined for " { $snippet "superclass" } " in " { $snippet "assoc" } " into " { $snippet "engine" } "'s methods table." }
$low-level-note ;

HELP: copy-superclasses-methods
{ $values { "class" class } { "engine" predicate-engine } { "assoc" assoc } }
{ $description "Copies methods from all superclasses of " { $snippet "class" } " found in " { $snippet "assoc" } " into " { $snippet "engine" } "." }
$low-level-note ;

HELP: convert-tuple-inheritance
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Copies superclass methods into subclass engines in " { $snippet "assoc" } " so that methods on incomparable classes containing a superclass and subclass are sorted and selected properly." }
$low-level-note ;

HELP: <tuple-dispatch-engine>
{ $values { "methods" assoc } { "engine" tuple-dispatch-engine } }
{ $description "Constructs a " { $link tuple-dispatch-engine } " from tuple class " { $snippet "methods" } " by propagating superclass methods and grouping by echelon." }
$low-level-note ;

HELP: convert-tuple-methods
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Replaces tuple subclass entries in " { $snippet "assoc" } " with a " { $link tuple-dispatch-engine } " under " { $link tuple } "." }
$low-level-note ;

HELP: tag-dispatch-engine
{ $class-description "Top-level dispatch engine that dispatches on the VM type tag of an object." }
{ $slots
    { "methods" "an assoc mapping built-in classes to sub-engines or method words" }
} ;

HELP: <tag-dispatch-engine>
{ $values { "methods" assoc } { "tag-dispatch-engine" tag-dispatch-engine } }
{ $description "Constructs a new " { $link tag-dispatch-engine } " from " { $snippet "methods" } "." }
$low-level-note ;

HELP: <engine>
{ $values { "assoc" assoc } { "engine" tag-dispatch-engine } }
{ $description "Builds a dispatch engine tree from a class-to-method table " { $snippet "assoc" } "." }
$low-level-note ;

HELP: compile-engine
{ $values { "engine" object } { "obj" object } }
{ $contract "Compiles a dispatch " { $snippet "engine" } " into the runtime decision tree table or executable word used by VM method dispatch." }
$low-level-note ;

HELP: compile-engines
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Maps " { $link compile-engine } " over the values of " { $snippet "assoc" } "." }
$low-level-note ;

HELP: compile-engines*
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Maps " { $link compile-engine } " over each entry of " { $snippet "assoc" } " with its key class bound to " { $link assumed } "." }
$low-level-note ;

HELP: direct-dispatch-table
{ $values { "assoc" assoc } { "n" integer } { "table" array } }
{ $description "Constructs a dispatch array of length " { $snippet "n" } " initialized to " { $link default } " and populated from integer-keyed " { $snippet "assoc" } "." }
$low-level-note ;

HELP: tag-number
{ $values { "class" class } { "n" integer } }
{ $description "Outputs the VM type tag number of a built-in " { $snippet "class" } "." }
$low-level-note ;

HELP: build-fast-hash
{ $values { "methods" assoc } { "buckets" array } }
{ $description "Distributes compiled tuple class " { $snippet "methods" } " into hash buckets keyed by class hashcode for echelon dispatch." }
$low-level-note ;

HELP: predicate-engine-word
{ $class-description "The class of generated helper words representing compiled " { $link predicate-engine } " decision chains." } ;

HELP: predicate-engines
{ $var-description "Holds an assoc mapping classes to their compiled " { $link predicate-engine-word } " instances during decision tree compilation." } ;

HELP: sort-methods
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Sorts the entries of " { $snippet "assoc" } " by their key classes in dispatch precedence order." }
$low-level-note ;

HELP: quote-methods
{ $values { "assoc" assoc } { "assoc'" assoc } }
{ $description "Wraps each method word value in " { $snippet "assoc" } " in a quotation that drops the tested object before calling the method." }
$low-level-note ;

HELP: find-predicate-engine
{ $values { "classes" sequence } { "word" { $maybe word } } }
{ $description "Searches " { $link predicate-engines } " for the first class in " { $snippet "classes" } " with a compiled predicate engine word, or outputs " { $link f } "." }
$low-level-note ;

HELP: next-predicate-engine
{ $values { "engine" predicate-engine } { "word" word } }
{ $description "Outputs the fallback predicate engine word for " { $snippet "engine" } " by searching its class's superclasses in " { $link predicate-engines } ", falling back to " { $link default } "." }
$low-level-note ;

HELP: methods-with-default
{ $values { "engine" predicate-engine } { "assoc" assoc } }
{ $description "Clones " { $snippet "engine" } "'s methods table and sets " { $link object } " to the result of " { $link next-predicate-engine } "." }
$low-level-note ;

HELP: keep-going?
{ $values { "assoc" sequence } { "?" boolean } }
{ $description "Tests whether the class of the second entry in " { $snippet "assoc" } " is a superclass of " { $link assumed } ", indicating that the first entry is shadowed and can be pruned." }
$low-level-note ;

HELP: unreachable
{ $description "Throws an " { $link unreachable } " error." }
{ $error-description "Thrown if an unreachable empty predicate dispatch branch is ever executed." } ;

HELP: prune-redundant-predicates
{ $values { "assoc" sequence } { "default" quotation } { "assoc'" sequence } }
{ $description "Removes leading entries from " { $snippet "assoc" } " that are redundant given " { $link assumed } ", outputting the fallback quotation " { $snippet "default" } " and the remaining predicate entries " { $snippet "assoc'" } "." }
$low-level-note ;

HELP: class-predicates
{ $values { "assoc" assoc } }
{ $description "Replaces each class key in " { $snippet "assoc" } " with a quotation that duplicates the object and runs the class's predicate definition." }
$low-level-note ;

HELP: <predicate-engine-word>
{ $values { "word" predicate-engine-word } }
{ $description "Creates a new uninterned " { $link predicate-engine-word } " owned by the current " { $link generic-word } "." }
$low-level-note ;

HELP: define-predicate-engine
{ $values { "alist" quotation } { "word" predicate-engine-word } }
{ $description "Creates a new " { $link predicate-engine-word } ", defines it with " { $snippet "alist" } ", and registers it in the current " { $link generic-word } "'s " { $snippet "\"engines\"" } " property." }
$low-level-note ;

HELP: compile-predicate-engine
{ $values { "engine" predicate-engine } { "word" word } }
{ $description "Compiles " { $snippet "engine" } " into a direct target method word or a newly defined " { $link predicate-engine-word } "." }
$low-level-note ;

HELP: build-decision-tree
{ $values { "generic" generic } { "methods" array } }
{ $description "Forgets any existing predicate engine words for " { $snippet "generic" } " and compiles its methods into a fresh dispatch decision tree." }
$low-level-note ;

HELP: inline-cache-quots
{ $values { "word" generic } { "methods" array } { "pic-quot/f" { $maybe quotation } } { "pic-tail-quot/f" { $maybe quotation } } }
{ $contract "Outputs polymorphic inline cache entry quotations (normal and tail call) for " { $snippet "word" } " with decision tree " { $snippet "methods" } ", or " { $link f } " if inline caching is not supported." }
$low-level-note ;

HELP: define-inline-cache-quot
{ $values { "word" generic } { "methods" array } }
{ $description "Sets " { $snippet "word" } "'s inline cache quotations from " { $link inline-cache-quots } "." }
$low-level-note ;

HELP: mega-cache-quot
{ $values { "methods" array } { "quot/f" { $maybe quotation } } }
{ $contract "Outputs the megamorphic dispatch quotation defining a generic word for decision tree " { $snippet "methods" } " under the active " { $link combination } "." }
$low-level-note ;
