! Copyright (C) 2007, 2009 Slava Pestov, Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: assocs effects help.markup help.syntax kernel quotations
words ;
IN: memoize

ARTICLE: "memoize" "Memoization"
"The " { $vocab-link "memoize" } " vocabulary implements a simple form of memoization, which is when a word caches results for every unique set of inputs that is supplied. Calling a memoized word with the same inputs more than once does not recalculate anything."
$nl
"Memoization is useful in situations where the set of possible inputs is small, but the results are expensive to compute and should be cached. Memoized words should not have any side effects."
$nl
"Defining a memoized word at parse time:"
{ $subsections POSTPONE: MEMO: }
"Defining a memoized word at run time:"
{ $subsections
    define-memoized
    define-identity-memoized
    (define-memoized)
    memoized
}
"Memoizing quotations directly:"
{ $subsections
    memoize-quot
    identity-memoize-quot
}
"Clearing memoized results:"
{ $subsections
    reset-memoized
    invalidate-memoized
} ;

ABOUT: "memoize"

HELP: (define-memoized)
{ $values
    { "word" word }
    { "quot" quotation }
    { "effect" effect }
    { "hashtable" object }
}
{ $description "Low-level helper that defines " { $snippet "word" } " as a memoized word using " { $snippet "quot" } ", " { $snippet "effect" } ", and the backing cache " { $snippet "hashtable" } " (an " { $link assoc } " for words with inputs, or a two-element array for zero-input words)." } ;

HELP: define-memoized
{ $values { "word" word } { "quot" quotation } { "effect" effect } }
{ $description "Defines the given word at run time as one which memoizes its outputs given a particular input." } ;

HELP: define-identity-memoized
{ $values { "word" word } { "quot" quotation } { "effect" effect } }
{ $description "Defines " { $snippet "word" } " at run time as a memoized word that caches results keyed by object identity (" { $link eq? } ") instead of value equality." } ;

HELP: memoized
{ $class-description "Predicate class of memoized words defined with " { $link POSTPONE: MEMO: } ", " { $link POSTPONE: IDENTITY-MEMO: } ", " { $link define-memoized } ", or " { $link define-identity-memoized } "." } ;

HELP: memoize-quot
{ $values
    { "quot" quotation }
    { "effect" effect }
    { "memo-quot" quotation }
}
{ $description "Outputs a new quotation that wraps " { $snippet "quot" } " (with stack effect " { $snippet "effect" } ") in a memoization cache keyed by value equality." } ;

HELP: identity-memoize-quot
{ $values
    { "quot" quotation }
    { "effect" effect }
    { "memo-quot" quotation }
}
{ $description "Outputs a new quotation that wraps " { $snippet "quot" } " (with stack effect " { $snippet "effect" } ") in a memoization cache keyed by object identity (" { $link eq? } ")." } ;

HELP: reset-memoized
{ $values { "word" memoized } }
{ $description "Clears all cached results stored for the memoized word " { $snippet "word" } "." } ;

HELP: invalidate-memoized
{ $values
    { "inputs..." "input values matching the memoized word's inputs" }
    { "word" memoized }
}
{ $description "Removes the cached entry for " { $snippet "inputs..." } " from the memoized word " { $snippet "word" } ". For zero-input memoized words, clears the single cached value." } ;

HELP: MEMO:
{ $syntax "MEMO: word ( stack -- effect ) definition... ;" }
{ $values { "word" "a new word to define" } { "definition" "a word definition" } }
{ $description "Defines the given word at parse time as one which memoizes its output given a particular input. The stack effect is mandatory." } ;

{ define-memoized define-identity-memoized POSTPONE: MEMO: POSTPONE: IDENTITY-MEMO: } related-words
