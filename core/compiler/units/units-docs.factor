USING: arrays classes classes.tuple.private compiler.units.private
definitions generic help.markup help.syntax kernel kernel.private
math parser quotations sequences sets source-files
stack-checker.errors words ;
IN: compiler.units

ARTICLE: "compilation-units-internals" "Compilation units internals"
"These words do not need to be called directly, and only serve to support the implementation."
$nl
"Compiling a set of words:"
{ $subsections
    compile
    without-optimizer
    compiler-impl
}
"Words called to associate a definition with a compilation unit and a source file location:"
{ $subsections
    <definitions>
    remember-definition
    remember-class
    fake-definition
    throw-redefine-error
}
"Forward reference checking (see " { $link "definition-checking" } "):"
{ $subsections forward-reference? }
"Compiler hooks called during compilation units. If the optimizing compiler is loaded, these compile new words with the " { $link "compiler" } ":"
{ $subsections
    recompile
    to-recompile
    update-call-sites
    changed-call-sites
    process-forgotten-words
    filter-word-defs
}
"Effect counter tracking:"
{ $subsections
    effect-counter
    always-bump-effect-counter?
}
"Definition observers:"
{ $subsections
    definition-observers
    add-definition-observer
    remove-definition-observer
    notify-definition-observers
    definitions-changed
}
"Low-level compiler interface exported by the Factor VM:"
{ $subsections modify-code-heap }
"Variables maintaining state within a compilation unit:"
{ $subsections
    new-definitions
    old-definitions
    changed-definitions
    maybe-changed
    outdated-generics
    outdated-tuples
} ;

ARTICLE: "compilation-units" "Compilation units"
"A " { $emphasis "compilation unit" } " scopes a group of related definitions. They are compiled and entered into the system in one atomic operation."
$nl
"When a source file is being parsed, all definitions are part of a single compilation unit, unless the " { $link POSTPONE: << } " parsing word is used to create nested compilation units."
$nl
"Code installed by a nested unit may refer to words still awaiting compilation in an enclosing unit. The enclosing unit then updates existing call sites when it installs those words. An empty nested unit does not require this update. Explicit calls to " { $link compile } " also invalidate the new-word assumptions of unfinished units."
$nl
"Words defined in a compilation unit may not be called until the compilation unit is finished. The parser detects this case for parsing words and throws a " { $link staging-violation } ". Similarly, an attempt to use a macro from a word defined in the same compilation unit will throw a " { $link transform-expansion-error } ". Calling any other word from within its own compilation unit throws an " { $link undefined } " error."
$nl
"This means that parsing words and macros generally cannot be used in the same source file as they are defined. There are two means of getting around this:"
{ $list
    { "The simplest way is to split off the parsing words and macros into sub-vocabularies; perhaps suffixed by " { $snippet ".syntax" } " and " { $snippet ".macros" } "." }
    { "Alternatively, nested compilation units can be created using " { $link "syntax-immediate" } "." }
}
"Parsing words which create new definitions at parse time will implicitly add them to the compilation unit of the current source file."
$nl
"Code which creates new definitions at run time will need to explicitly create a compilation unit with a combinator. There is an additional combinator used by the parser to implement " { $link "syntax-immediate" } "."
{ $subsections with-compilation-unit with-nested-compilation-unit }
"Additional topics:"
{ $subsections "compilation-units-internals" } ;

ABOUT: "compilation-units"

HELP: bump-effect-counter?
{ $values { "?" boolean } }
{ $description "Whether the " { $link REDEFINITION-COUNTER } " should be increased." } ;

HELP: new-definitions
{ $var-description "Stores a pair of sets where the members form the set of definitions which were defined so far by the current parsing of " { $link current-source-file } "." } ;

HELP: forgotten-definitions
{ $var-description "All definitions (words and vocabs) that have been forgotten in the current compilation unit." } ;

HELP: old-definitions
{ $var-description "Stores a pair of sets where the members form the set of definitions which were defined by " { $link current-source-file } " the most recent time it was loaded." } ;

HELP: redefine-error
{ $values { "definition" "a definition specifier" } }
{ $description "Throws a " { $link redefine-error } "." }
{ $error-description "Indicates that a single source file contains two definitions for the same artifact, one of which shadows the other. This is an error since it indicates a likely mistake, such as two words accidentally named the same by the developer; the error is restartable." } ;

HELP: remember-definition
{ $values { "definition" "a definition specifier" } { "loc" "a " { $snippet "{ path line# }" } " pair" } }
{ $description "Saves the location of a definition and associates this definition with the current source file." } ;

HELP: with-compilation-unit
{ $values { "quot" quotation } }
{ $description "Calls a quotation in a new compilation unit. The quotation can define new words and classes, as well as forget words. When the quotation returns, any changed words are recompiled, and changes are applied atomically." }
{ $notes "Calls to " { $link with-compilation-unit } " may be nested."
$nl
"The parser wraps every source file in a compilation unit, so parsing words may define new words without having to perform extra work; to define new words at any other time, you must wrap your defining code with this combinator."
$nl
"Since compilation is relatively expensive, you should try to batch up as many definitions into one compilation unit as possible." } ;

HELP: with-nested-compilation-unit
{ $values { "quot" quotation } }
{ $description "Calls a quotation in a new compilation unit. The only difference between this word and " { $link with-compilation-unit } " is that variables used by the parser to associate definitions with source files are not rebound." }
{ $notes "This word is used by " { $link "syntax-immediate" } " to ensure that definitions in nested blocks are correctly recorded. User code should not depend on parser internals in such a way that calling this combinator is required." } ;

HELP: recompile
{ $values { "words" { $sequence word } } { "definitions" "an array of word/compiled-definition pair arrays" } }
{ $contract "Internal word which compiles words. Called at the end of " { $link with-compilation-unit } "." } ;

HELP: to-recompile
{ $values { "words" sequence } }
{ $description "Sequence of words that will be recompiled by the compilation unit. The non-optimizing compiler only recompiles words whose definitions has changed. But the optimizing compiler, which can perform optimizations such as inlining, recompiles words that depends on the changed words." } ;

HELP: no-compilation-unit
{ $values { "word" word } }
{ $description "Throws a " { $link no-compilation-unit } " error." }
{ $error-description "Thrown when an attempt is made to define a word outside of a " { $link with-compilation-unit } " combinator." } ;

HELP: modify-code-heap
{ $values { "alist" "an array of word/code pairs" } { "update-existing?" boolean } { "reset-pics?" boolean } }
{ $description "Lowest-level primitive for defining words. Associates words with code blocks in the code heap."
$nl
"The alist maps words to one of the following:"
{ $list
    { "a quotation - in this case, the quotation is compiled with the non-optimizing compiler and the word will call the quotation when executed." }
    { "a 6-element array " { $snippet "{ parameters literals relocation labels code stack-frame-size }" } " - in this case, a code heap block is allocated with the given data and the word will call the code block when executed. This is used by the optimizing compiler." }
}
"If any of the redefined words may already be referenced by other words in the code heap, from outside of the compilation unit, then a scan of the code heap must be performed to update all word call sites. Passing " { $link t } " as the " { $snippet "update-existing?" } " parameter enables this code path."
$nl
"If classes, methods or generic words were redefined, then inline cache call sites need to be updated as well. Passing " { $link t } " as the " { $snippet "reset-pics?" } " parameter enables this code path."
}
{ $examples
  "Manually creating a word using the non-optimizing compiler:"
  { $example
    "USING: compiler.units io ;"
    "IN: scratchpad"
    ": foo ( -- ) ;"
    "{ { foo [ \"hello!\" print ] } } t t modify-code-heap foo"
    "hello!"
  }
}
{ $notes "This word is called at the end of " { $link with-compilation-unit } "." } ;

HELP: compile
{ $values { "words" { $sequence word } } }
{ $description "Compiles a set of words." } ;

HELP: <definitions>
{ $values { "pair" "a two-element array of empty sets" } }
{ $description "Creates a pair of empty sets for tracking non-class and class definitions in a compilation unit." } ;

HELP: throw-redefine-error
{ $values { "definition" "a definition specifier" } }
{ $description "Throws a restartable " { $link redefine-error } " for " { $snippet "definition" } "." } ;

HELP: fake-definition
{ $values { "definition" "a definition specifier" } }
{ $description "Removes " { $snippet "definition" } " from " { $link old-definitions } " so that it is not treated as removed or forward-referenced when the current source file finishes parsing." } ;

HELP: remember-class
{ $values { "class" class } { "loc" "a " { $snippet "{ path line# }" } " pair" } }
{ $description "Saves the location of a class definition and associates it with the current source file in " { $link new-definitions } "." }
{ $errors "Throws a " { $link redefine-error } " if the class has already been defined in the current compilation unit." } ;

HELP: forward-reference?
{ $values { "word" word } { "?" boolean } }
{ $description "Tests whether " { $snippet "word" } " was defined in " { $link old-definitions } " and has not yet been redefined in " { $link new-definitions } "." } ;

HELP: compiler-impl
{ $var-description "Stores the current compiler implementation object used by hooks such as " { $link recompile } " and " { $link to-recompile } ", or " { $link f } " for the non-optimizing compiler." } ;

HELP: update-call-sites
{ $values { "class" class } { "generic" generic } { "words" sequence } }
{ $contract "Hook on " { $link compiler-impl } " that returns a sequence of words calling " { $snippet "generic" } " that must be recompiled when methods on " { $snippet "class" } " change." } ;

HELP: changed-call-sites
{ $values { "class" class } { "generic" generic } }
{ $description "Computes the call sites affected by a change to " { $snippet "generic" } " on " { $snippet "class" } " via " { $link update-call-sites } " and marks each affected word with " { $link changed-definition } "." } ;

HELP: process-forgotten-words
{ $values { "words" { $sequence word } } }
{ $contract "Hook on " { $link compiler-impl } " called at the end of a compilation unit to clean up compiler metadata for words that have been forgotten." } ;

HELP: filter-word-defs
{ $values { "defset" set } { "words" sequence } }
{ $description "Extracts all " { $link word } " instances from the definition set " { $snippet "defset" } "." } ;

HELP: without-optimizer
{ $values { "quot" quotation } }
{ $description "Calls " { $snippet "quot" } " with " { $link compiler-impl } " bound to " { $link f } ", disabling the optimizing compiler." } ;

HELP: definition-observers
{ $var-description "Stores a sequence of observer objects notified via " { $link definitions-changed } " at the end of a compilation unit." } ;

HELP: definitions-changed
{ $values { "set" set } { "obj" object } }
{ $contract "Notifies observer " { $snippet "obj" } " that the definitions in " { $snippet "set" } " were added, changed, or forgotten in a compilation unit." } ;

HELP: add-definition-observer
{ $values { "obj" object } }
{ $description "Adds " { $snippet "obj" } " to " { $link definition-observers } " so that " { $link definitions-changed } " is called on it when definitions change." } ;

HELP: remove-definition-observer
{ $values { "obj" object } }
{ $description "Removes " { $snippet "obj" } " from " { $link definition-observers } "." } ;

HELP: notify-definition-observers
{ $values { "set" set } }
{ $description "Calls " { $link definitions-changed } " with " { $snippet "set" } " on every observer registered in " { $link definition-observers } "." } ;

HELP: effect-counter
{ $values { "n" integer } }
{ $description "Outputs the current value of " { $link REDEFINITION-COUNTER } ", which is incremented whenever word stack effects may have changed." } ;

HELP: always-bump-effect-counter?
{ $values { "defspec" "a definition specifier" } { "?" boolean } }
{ $contract "Tests whether modifying " { $snippet "defspec" } " should always increment " { $link effect-counter } "." } ;
