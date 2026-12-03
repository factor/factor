USING: classes compiler.units definitions effects help.markup
help.syntax kernel parser quotations sequences strings vocabs ;
IN: words

HELP: make-recursive
{ $values { "word" word } }
{ $description "Marks a word as recursive. Methods for generated words may also mark the wrapper through which recursive calls enter the implementation." } ;

ARTICLE: "interned-words" "Looking up and creating words"
"A word is said to be " { $emphasis "interned" } " if it is a member of the vocabulary named by its vocabulary slot. Otherwise, the word is " { $emphasis "uninterned" } "."
$nl
"Words whose names are known at parse time -- that is, most words making up your program -- can be referenced in source code by stating their name. However, the parser itself, and sometimes code you write, will need to look up words dynamically."
$nl
"Parsing words add definitions to the current vocabulary. When a source file is being parsed, the current vocabulary is initially set to " { $vocab-link "scratchpad" } ". The current vocabulary may be changed with the " { $link POSTPONE: IN: } " parsing word (see " { $link "word-search" } ")."
{ $subsections
    create-word
    create-word-in
    lookup-word
    reveal
    check-create
    bad-create
    last-word
    set-last-word
} ;

ARTICLE: "uninterned-words" "Uninterned words"
"A word that is not a member of any vocabulary is said to be " { $emphasis "uninterned" } "."
$nl
"The class of uninterned words:"
{ $subsections uninterned-word }
"There are several ways of creating an uninterned word:"
{ $subsections
    <word>
    <uninterned-word>
    gensym
    define-temp
    define-temp-syntax
} ;

ARTICLE: "colon-definition" "Colon definitions"
"All words have associated definition " { $link "quotations" } ". A word's definition quotation is called when the word is executed. A " { $emphasis "colon definition" } " is a word where this quotation is supplied directly by the user. This is the simplest and most common type of word definition."
$nl
"Defining words at parse time:"
{ $subsections
    POSTPONE: :
    POSTPONE: ;
}
"Defining words at run time:"
{ $subsections
    define
    define-declared
    define-inline
    define-syntax
    set-stack-effect
    changed-effect
    parsing-word
}
"Resetting word definitions and declarations:"
{ $subsections
    reset-word
    reset-generic
}
"Word definitions must declare their stack effect. See " { $link "effects" } "."
$nl
"All other types of word definitions, such as " { $link "words.symbol" } " and " { $link "generic" } ", are just special cases of the above." ;

ARTICLE: "primitives" "Primitives"
"Primitives are words defined in the Factor VM. They provide the essential low-level services to the rest of the system."
{ $subsections
    primitive
    primitive?
    ensure-primitive
    invalid-primitive
} ;

ARTICLE: "deferred" "Deferred words and mutual recursion"
"Words cannot be referenced before they are defined; that is, source files must order definitions in a strictly bottom-up fashion. This is done to simplify the implementation, facilitate better parse time checking and remove some odd corner cases; it also encourages better coding style."
$nl
"Sometimes this restriction gets in the way, for example when defining mutually-recursive words; one way to get around this limitation is to make a forward definition."
{ $subsections POSTPONE: DEFER: }
"The class of deferred word definitions:"
{ $subsections
    deferred
    deferred?
}
"Deferred words throw an error when called:"
{ $subsections
    undefined
    undefined-word
    undefined-def
}
"Deferred words are just compound definitions in disguise. The following two lines are equivalent:"
{ $code
    "DEFER: foo"
    ": foo ( -- * ) undefined ;"
} ;

ARTICLE: "declarations" "Compiler declarations"
"Compiler declarations are parsing words that set a word property in the most recently defined word. They appear after the final " { $link POSTPONE: ; } " of a word definition:"
{ $code ": cubed ( x -- y ) dup dup * * ; foldable" }
"Compiler declarations assert that the word follows a certain contract, enabling certain optimizations that are not valid in general."
{ $subsections
    POSTPONE: inline
    POSTPONE: foldable
    POSTPONE: flushable
    POSTPONE: recursive
}
"Programmatically querying and setting declarations:"
{ $subsections
    inline?
    make-inline
    cannot-be-inline
    recursive?
    inline-recursive?
    make-recursive
    flushable?
    make-flushable
    foldable?
    make-foldable
    deprecated?
    make-deprecated
    delimiter?
}
"It is entirely up to the programmer to ensure that the word satisfies the contract of a declaration. Furthermore, if a generic word is declared " { $link POSTPONE: foldable } " or " { $link POSTPONE: flushable } ", all methods must satisfy the contract. Unspecified behavior may result if a word does not follow the contract of one of its declarations."
{ $see-also "effects" } ;

ARTICLE: "word-props" "Word properties"
"Each word has a hashtable of properties."
{ $subsections
    word-prop
    word-prop?
    set-word-prop
    change-word-prop
    remove-word-prop
    remove-word-props
}
"The stack effect of the above two words is designed so that it is most convenient when " { $snippet "name" } " is a literal pushed on the stack right before executing this word."
$nl
"The following are some of the properties used by the library:"
{ $table
  { { $strong "Property" } { $strong "Documentation" } }
  {
      { $snippet "\"declared-effect\"" } { $link "effects" }
  }
  {
      {
          { $snippet "\"inline\"" } ", "
          { $snippet "\"foldable\"" } ", "
          { $snippet "\"flushable\"" } ", "
          { $snippet "\"recursive\"" }
      }
      { $link "declarations" }
  }
  {
      {
          { $snippet "\"help\"" } ", "
          { $snippet "\"help-loc\"" } ", "
          { $snippet "\"help-parent\"" }
      }
      { "Where word help is stored - " { $link "writing-help" } }
  }
  {
      { $snippet "\"intrinsic\"" }
      { "Quotation run by the compiler during cfg building to emit the word inline." }
  }
  {
      { $snippet "\"loc\"" }
      { "Location information - " { $link where } }
  }
  {
      { { $snippet "\"methods\"" } ", " { $snippet "\"combination\"" } }
      { "Set on generic words - " { $link "generic" } }
  }
  {
      {
          { $snippet "\"outputs\"" } ", "
          { $snippet "\"input-classes\"" } ", "
          { $snippet "\"default-output-classes\"" }
      }
      { "A bunch of metadata used during the value propagation step of the compilation to produce type-optimized code." }
  }
  {
      { $snippet "\"parsing\"" }
      { $link "parsing-words" }
  }
  {
      { $snippet "\"predicating\"" }
      "Set on class predicates, stores the corresponding class word."
  }
  {
      { { $snippet "\"reading\"" } ", " { $snippet "\"writing\"" } }
      { "Set on slot accessor words - " { $link "slots" } }
  }
  {
      { $snippet "\"specializer\"" }
      { $link "hints" }
  }
  {
      {
          { $snippet "\"dependencies\"" } ", "

      }
      { "Used by the optimizing compiler when forgetting words for fast dependency lookup. See " { $link "compilation-units" } "." }
  }
  {
      { $snippet "\"generic-call-sites\"" }
      { "Set on some generic words." }
  }
}
"Properties which are defined for classes only:"
{ $table
    { { $strong "Property" } { $strong "Documentation" } }
    { { $snippet "\"class\"" } { "A boolean indicating whether this word is a class - " { $link "classes" } } }

    { { $snippet "\"coercer\"" } { "A quotation for converting the top of the stack to an instance of this class" } }

    { { $snippet "\"constructor\"" } { $link "tuple-constructors" } }

    { { $snippet "\"type\"" } { $link "builtin-classes" } }

    { { { $snippet "\"superclass\"" } ", " { $snippet "\"predicate-definition\"" } } { $link "predicates" } }

    { { $snippet "\"members\"" } { { $link "unions" } ", " { $link "maybes" } } }
    {
        { $snippet "\"instances\"" }
        { "Lists the instances of the mixin class and where they are defined - " { $link "mixins" } }
    }
    {
        { $snippet "\"predicate\"" }
        { "A quotation that tests if the top of the stack is an instance of this class - " { $link "class-predicates" } }
    }
    { { $snippet "\"slots\"" } { $link "slots" } }
    {
        {
            { $snippet "\"superclass\"" } ", "
            { $snippet "\"predicate-definition\"" }
        }
        { $link "predicates" }
    }
    { { $snippet "\"type\"" } { $link "builtin-classes" } }
} ;

ARTICLE: "word.private" "Word implementation details"
"The " { $snippet "def" } " slot of a word holds a " { $link quotation } " instance that is called when the word is executed."
$nl
"Primitives to inspect machine code for a word:"
{ $subsections
    word-code
    word-optimized?
}
"Subwords, parent words, and cross-referencing:"
{ $subsections
    subwords
    parent-word
    crossref?
}
"Bootstrap support:"
{ $subsections
    bootstrapping?
    if-bootstrapping
    target-word
    bootstrap-word
} ;

ARTICLE: "words.introspection" "Word introspection"
"Word introspection facilities and implementation details are found in the " { $vocab-link "words" } " vocabulary."
$nl
"Word objects contain several slots:"
{ $table
    { { $snippet "name" } "a word name" }
    { { $snippet "vocabulary" } "a word vocabulary name" }
    { { $snippet "def" } "a definition quotation" }
    { { $snippet "props" } "an assoc of word properties, including documentation and other metadata" }
}
"Words are instances of a class."
{ $subsections
    word
    word?
}
"Words implement the definition protocol; see " { $link "definitions" } "."
{ $subsections
    "interned-words"
    "uninterned-words"
    "word-props"
    "word.private"
} ;

ARTICLE: "words" "Words"
"Words are the Factor equivalent of functions or procedures in other languages. Words are essentially named " { $link "quotations" } "."
$nl
"There are two ways of creating word definitions:"
{ $list
    "using parsing words at parse time."
    "using defining words at run time."
}
"The latter is a more dynamic feature that can be used to implement code generation and such, and in fact parse time defining words are implemented in terms of run time defining words."
$nl
"Types of words:"
{ $subsections
    "colon-definition"
    "words.symbol"
    "words.alias"
    "words.constant"
    "primitives"
}
"Advanced topics:"
{ $subsections
    "deferred"
    "declarations"
    "words.introspection"
    "word-props"
}
{ $see-also "vocabularies" "vocabs.loader" "definitions" "see" } ;

ABOUT: "words"

HELP: changed-effect
{ $values { "word" word } }
{ $description "Signals to the compilation unit that the effect of the word has changed. It causes all words that depend on it to be recompiled in response." }
{ $see-also changed-effects } ;

HELP: deferred
{ $class-description "The class of deferred words created by " { $link POSTPONE: DEFER: } "." } ;

{ deferred POSTPONE: DEFER: } related-words

HELP: undefined
{ $error-description "This error is thrown in two cases, and the debugger's summary message reflects the cause:"
    { $list
        { "A word was executed before being compiled. For example, this can happen if a macro is defined in the same compilation unit where it was used. See " { $link "compilation-units" } " for a discussion." }
        { "A word defined with " { $link POSTPONE: DEFER: } " was executed. Since this syntax is usually used for mutually-recursive word definitions, executing a deferred word usually indicates a programmer mistake." }
    }
} ;

HELP: primitive
{ $class-description "The class of primitive words." } ;

HELP: word-prop
{ $values { "word" word } { "name" "a property name" } { "value" "a property value" } }
{ $description "Retrieves a word property. Word property names are conventionally strings." } ;

HELP: set-word-prop
{ $values { "word" word } { "value" "a property value" } { "name" "a property name" } }
{ $description "Stores a word property. Word property names are conventionally strings." }
{ $side-effects "word" } ;

HELP: remove-word-prop
{ $values { "word" word } { "name" "a property name" } }
{ $description "Removes a word property, so future lookups will output " { $link f } " until it is set again. Word property names are conventionally strings." }
{ $side-effects "word" } ;

HELP: remove-word-props
{ $values { "word" word } { "seq" { $sequence "word property names" } } }
{ $description "Removes all listed word properties from the word." }
{ $side-effects "word" } ;

HELP: word-code
{ $values { "word" word } { "start" "the word's start address" } { "end" "the word's end address" } }
{ $description "Outputs the memory range containing the word's machine code." } ;

HELP: define
{ $values { "word" word } { "def" quotation } }
{ $description "Defines the word to call a quotation when executed. This is the run time equivalent of " { $link POSTPONE: : } "." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." }
{ $side-effects "word" } ;

HELP: reset-word
{ $values { "word" word } }
{ $description "Reset word declarations." }
$low-level-note
{ $side-effects "word" } ;

HELP: reset-generic
{ $values { "word" word } }
{ $description "Reset word declarations and generic word properties." }
$low-level-note
{ $side-effects "word" } ;

HELP: <word>
{ $values { "name" string } { "vocab" string } { "word" word } }
{ $description "Allocates a word with the specified name and vocabulary. User code should call " { $link <uninterned-word> } " to create uninterned words and " { $link create-word } " to create interned words, instead of calling this constructor directly." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." } ;

HELP: <uninterned-word>
{ $values { "name" string } { "word" word } }
{ $description "Creates an uninterned word with the specified name, that is not equal to any other word in the system." }
{ $notes "Unlike " { $link create-word } ", this word does not have to be called from inside " { $link with-compilation-unit } "." } ;

HELP: gensym
{ $values { "word" word } }
{ $description "Creates an uninterned word that is not equal to any other word in the system." }
{ $examples { $example "USING: prettyprint words ;"
    "gensym ."
    "( gensym )"
    }
}
{ $notes "Unlike " { $link create-word } ", this word does not have to be called from inside " { $link with-compilation-unit } "." } ;

HELP: bootstrapping?
{ $var-description "Set by the library while bootstrap is in progress. Some parsing words need to behave differently during bootstrap." } ;

HELP: last-word
{ $values { "word" word } }
{ $description "Outputs the most recently defined word." } ;

HELP: word
{ $class-description "The class of words. One notable subclass is " { $link class } ", the class of class words." } ;

{ last-word set-last-word save-location } related-words

HELP: set-last-word
{ $values { "word" word } }
{ $description "Sets the recently defined word." } ;

HELP: lookup-word
{ $values { "name" string } { "vocab" string } { "word" { $maybe word } } }
{ $description "Looks up a word in the dictionary. If the vocabulary or the word is not defined, outputs " { $link f } "." } ;

HELP: reveal
{ $values { "word" word } }
{ $description "Adds a newly-created word to the dictionary. Usually this word does not need to be called directly, and is only called as part of " { $link create-word } "." } ;

HELP: check-create
{ $values { "name" string } { "vocab" string } }
{ $description "Throws a " { $link check-create } " error if " { $snippet "name" } " or " { $snippet "vocab" } " is not a string." }
{ $error-description "Thrown if " { $link create-word } " is called with invalid parameters." } ;

HELP: create-word
{ $values { "name" string } { "vocab" string } { "word" word } }
{ $description "Creates a new word. If the vocabulary already contains a word with the requested name, outputs the existing word. The vocabulary must exist already; if it does not, you must call " { $link create-vocab } " first." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } ". Parsing words should call " { $link create-word-in } " instead of this word." } ;

{ POSTPONE: FORGET: forget forget* forget-vocab } related-words

HELP: target-word
{ $values { "word" word } { "target" word } }
{ $description "Looks up a word with the same name and vocabulary as the given word. Used during bootstrap to transfer host words to the target dictionary." } ;

HELP: bootstrap-word
{ $values { "word" word } { "target" word } }
{ $description "Looks up a word with the same name and vocabulary as the given word, performing a transformation to handle parsing words in the target dictionary. Used during bootstrap to transfer host words to the target dictionary." } ;

HELP: parsing-word?
{ $values { "object" object } { "?" boolean } }
{ $description "Tests if an object is a parsing word declared by " { $link POSTPONE: SYNTAX: } "." }
{ $notes "Outputs " { $link f } " if the object is not a word." } ;

HELP: define-declared
{ $values { "word" word } { "def" quotation } { "effect" effect } }
{ $description "Defines a word and declares its stack effect." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." }
{ $side-effects "word" } ;

HELP: define-temp
{ $values { "quot" quotation } { "effect" effect } { "word" word } }
{ $description "Creates an uninterned word that will call " { $snippet "quot" } " when executed." }
{ $notes
    "The following phrases are equivalent:"
    { $code "[ 2 2 + . ] call" }
    { $code "[ 2 2 + . ] ( -- ) define-temp execute" }
    "This word must be called from inside " { $link with-compilation-unit } "."
} ;

HELP: define-syntax
{ $values { "word" word } { "quot" quotation } }
{ $description "Defines a parsing word." }
{ $notes
    "This word must be called from inside " { $link with-compilation-unit } "."
} ;

HELP: define-temp-syntax
{ $values { "quot" quotation } { "word" word } }
{ $description "Creates an uninterned parsing word that will call " { $snippet "quot" } " when executed." }
{ $notes
    "This word must be called from inside " { $link with-compilation-unit } "."
} ;

HELP: delimiter?
{ $values { "obj" object } { "?" boolean } }
{ $description "Tests if an object is a delimiter word declared by " { $link POSTPONE: delimiter } "." }
{ $notes "Outputs " { $link f } " if the object is not a word." } ;

HELP: deprecated?
{ $values { "obj" object } { "?" boolean } }
{ $description "Tests if an object is " { $link POSTPONE: deprecated } "." }
{ $notes "Outputs " { $link f } " if the object is not a word." } ;

HELP: inline?
{ $values { "obj" object } { "?" boolean } }
{ $description "Tests if an object is " { $link POSTPONE: inline } "." }
{ $notes "Outputs " { $link f } " if the object is not a word." } ;

HELP: subwords
{ $values { "word" word } { "seq" sequence } }
{ $description "Lists all specializations for the given word." }
{ $examples
  { $example
    "USING: math.functions prettyprint words ;"
    "\\ sin subwords ."
    "{ M\\ object sin M\\ complex sin M\\ real sin M\\ float sin }"
  }
}
{ $notes "Outputs " { $link f } " if the word isn't generic." } ;

HELP: make-deprecated
{ $values { "word" word } }
{ $description "Declares a word as " { $link POSTPONE: deprecated } "." }
{ $side-effects "word" } ;

HELP: make-flushable
{ $values { "word" word } }
{ $description "Declares a word as " { $link POSTPONE: flushable } "." }
{ $side-effects "word" } ;

HELP: make-foldable
{ $values { "word" word } }
{ $description "Declares a word as " { $link POSTPONE: foldable } "." }
{ $side-effects "word" } ;

HELP: make-inline
{ $values { "word" word } }
{ $description "Declares a word as " { $link POSTPONE: inline } "." }
{ $side-effects "word" } ;

HELP: define-inline
{ $values { "word" word } { "def" quotation } { "effect" effect } }
{ $description "Defines a word and makes it " { $link POSTPONE: inline } "." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." }
{ $side-effects "word" } ;

HELP: word-optimized?
{ $values { "word" word } { "?" boolean } }
{ $description "Tests whether " { $snippet "word" } " is currently compiled by the optimizing compiler." } ;

HELP: change-word-prop
{ $values { "word" word } { "prop" "a property name" } { "quot" { $quotation ( ..a value -- ..b newvalue ) } } }
{ $description "Applies " { $snippet "quot" } " to the current value of property " { $snippet "prop" } " on " { $snippet "word" } " and stores the resulting value back into the word's properties hashtable." }
{ $side-effects "word" } ;

HELP: undefined-word
{ $values { "word" word } }
{ $description "Throws an " { $link undefined-word } " error." }
{ $error-description "Thrown by " { $link undefined } " when an undefined or deferred word is executed." } ;

HELP: undefined-def
{ $values { "quot" quotation } }
{ $description "Outputs the default definition quotation used for deferred words, which throws an " { $link undefined-word } " error when called." } ;

HELP: invalid-primitive
{ $values { "vocabulary" string } { "word" word } { "effect" effect } }
{ $description "Throws an " { $link invalid-primitive } " error." }
{ $error-description "Thrown by " { $link ensure-primitive } " when a " { $link POSTPONE: PRIMITIVE: } " declaration does not match an existing VM primitive's vocabulary, primitive status, or declared stack effect." } ;

HELP: ensure-primitive
{ $values { "vocabulary" string } { "word" word } { "effect" effect } }
{ $description "Checks that " { $snippet "word" } " is a VM primitive defined in " { $snippet "vocabulary" } " with declared stack effect " { $snippet "effect" } "." }
{ $errors "Throws an " { $link invalid-primitive } " error if the check fails." } ;

HELP: if-bootstrapping
{ $values { "true" quotation } { "false" quotation } }
{ $description "Calls " { $snippet "true" } " if " { $link bootstrapping? } " is set to a true value, or " { $snippet "false" } " otherwise." } ;

HELP: crossref?
{ $values { "word" word } { "?" boolean } }
{ $contract "Tests whether " { $snippet "word" } " should be included in cross-referencing metadata. By default, returns " { $link t } " for interned words that have not been forgotten." } ;

HELP: parent-word
{ $values { "word" word } { "word/f" { $maybe word } } }
{ $contract "Outputs the parent word of a generated subword (such as the generic word of a method), or " { $link f } " if " { $snippet "word" } " has no parent word." } ;

HELP: set-stack-effect
{ $values { "word" word } { "effect" effect } }
{ $description "Sets the " { $snippet "\"declared-effect\"" } " property of " { $snippet "word" } " to " { $snippet "effect" } ". If the effect changed, calls " { $link changed-effect } " on " { $snippet "word" } " and its " { $link subwords } "." }
{ $side-effects "word" } ;

HELP: word-prop?
{ $values { "obj" object } { "string" string } { "?" boolean } }
{ $description "Tests whether " { $snippet "obj" } " is a " { $link word } " with a true value for the word property named " { $snippet "string" } "." } ;

HELP: recursive?
{ $values { "obj" object } { "?" boolean } }
{ $description "Tests whether " { $snippet "obj" } " is a word declared " { $link POSTPONE: recursive } "." } ;

HELP: inline-recursive?
{ $values { "obj" object } { "?" boolean } }
{ $description "Tests whether " { $snippet "obj" } " is a word declared both " { $link POSTPONE: inline } " and " { $link POSTPONE: recursive } "." } ;

HELP: cannot-be-inline
{ $values { "word" word } }
{ $description "Throws a " { $link cannot-be-inline } " error." }
{ $error-description "Thrown when an attempt is made to declare a word " { $link POSTPONE: inline } " that cannot be inlined." } ;

HELP: flushable?
{ $values { "word" word } { "?" boolean } }
{ $contract "Tests whether " { $snippet "word" } " or its " { $link parent-word } " is declared " { $link POSTPONE: flushable } "." } ;

HELP: foldable?
{ $values { "word" word } { "?" boolean } }
{ $contract "Tests whether " { $snippet "word" } " or its " { $link parent-word } " is declared " { $link POSTPONE: foldable } "." } ;

HELP: uninterned-word
{ $class-description "The class of uninterned words whose " { $snippet "vocabulary" } " slot is " { $link f } "." } ;

HELP: bad-create
{ $values { "name" object } { "vocab" object } }
{ $description "Throws a " { $link bad-create } " error." }
{ $error-description "Thrown by " { $link check-create } " when " { $link create-word } " is called with a non-string word name or an invalid vocabulary." } ;

HELP: parsing-word
{ $class-description "The class of parsing words whose " { $snippet "\"parsing\"" } " word property is set." } ;
