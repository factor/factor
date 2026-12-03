! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax kernel math quotations
sequences.private words ;
IN: macros.expander

HELP: stack
{ $var-description "Dynamic variable holding a vector of pending literal arguments accumulated during macro expansion." } ;

HELP: begin
{ $description "Initializes the " { $link stack } " variable to a new empty vector at the start of expanding a quotation." } ;

HELP: end
{ $description "Flushes all pending literal values on " { $link stack } " into the output quotation via " { $vocab-link "make" } " (applying " { $link literalize } " to each) and clears " { $link stack } "." } ;

HELP: condomize?
{ $values { "obj" object } { "?" boolean } }
{ $description "Tests whether " { $snippet "obj" } " (or any element of an array or quotation-like sequence) must be wrapped by " { $link condomize } " before being pushed onto " { $link stack } " as a literal argument to a macro." } ;

HELP: condomize
{ $values { "obj" object } { "obj'" object } }
{ $description "Wraps values that satisfy " { $link condomize? } " (such as lambda forms inside arrays or quotations) so they can pass through macro expansion without being prematurely inspected or modified." } ;

HELP: literal
{ $values { "obj" object } }
{ $description "Pushes a literal value " { $snippet "obj" } " onto " { $link stack } ", first wrapping it with " { $link condomize } " if " { $link condomize? } " returns true." } ;

HELP: word,
{ $values { "word" word } }
{ $description "Flushes any pending literals on " { $link stack } " with " { $link end } " and emits " { $snippet "word" } " into the output quotation." } ;

HELP: macro-quot
{ $values { "word" word } { "quot/f" { $maybe quotation } } }
{ $description "Outputs the expansion quotation for " { $snippet "word" } " from its " { $snippet "\"transform-quot\"" } " or " { $snippet "\"macro\"" } " word property, or " { $link f } " if " { $snippet "word" } " is neither a compiler transform nor a macro." } ;

HELP: macro-effect
{ $values { "word" word } { "n" integer } }
{ $description "Outputs the number of literal input arguments required to expand " { $snippet "word" } ", from its " { $snippet "\"transform-n\"" } " word property or the input length of its declared stack effect." } ;

HELP: expand-macro?
{ $values { "word" word } { "quot" { $maybe quotation } } { "?" boolean } }
{ $description "Checks whether " { $snippet "word" } " can be expanded using the literals currently on " { $link stack } ". Outputs its expansion quotation and " { $link t } " if " { $snippet "word" } " does not have the " { $snippet "\"no-parse-expand\"" } " property, has a " { $link macro-quot } ", and " { $link stack } " has at least " { $link macro-effect } " entries; otherwise outputs " { $link f } " and " { $link f } "." } ;

HELP: expand-macro
{ $values { "word" word } { "quot" quotation } }
{ $description "Attempts to expand " { $snippet "word" } " by calling its expansion quotation " { $snippet "quot" } " against " { $link stack } " and recursively expanding the resulting quotation with " { $link expand-macros* } ". If expansion throws an error, falls back to emitting " { $snippet "word" } " with " { $link word, } "." } ;

HELP: expand-dispatch?
{ $values { "word" word } { "?" boolean } }
{ $description "Tests whether " { $snippet "word" } " is " { $link dispatch } " and " { $link stack } " contains at least one pending literal argument." } ;

HELP: expand-dispatch
{ $description "Expands a " { $link dispatch } " call whose branch sequence is on top of " { $link stack } ", recursively expanding macros in each branch and emitting code that evaluates the branches and dispatches to the selected quotation." } ;

HELP: expand-macros*
{ $values { "obj" object } }
{ $description "Processes a single element " { $snippet "obj" } " during macro expansion, pushing literals onto " { $link stack } ", expanding macros or " { $link dispatch } " calls when enough literal arguments are available, or emitting words into the output quotation." } ;

HELP: expand-macros
{ $values { "quot" quotation } { "quot'" quotation } }
{ $description "Expands macro and compiler transform calls in " { $snippet "quot" } " whose literal inputs immediately precede the call, outputting the expanded quotation." } ;

ARTICLE: "macros.expander" "Macro expander"
"The " { $vocab-link "macros.expander" } " vocabulary implements parse-time and debugging macro expansion for quotations whose macro inputs appear immediately before the macro call."
$nl
"Top-level expansion:"
{ $subsections
    expand-macros
    expand-macros*
}
"Literal stack management:"
{ $subsections
    stack
    begin
    end
    literal
    word,
}
"Macro and dispatch expansion helpers:"
{ $subsections
    macro-quot
    macro-effect
    expand-macro?
    expand-macro
    expand-dispatch?
    expand-dispatch
}
"Protecting non-standard literal forms during expansion:"
{ $subsections
    condomize?
    condomize
} ;

ABOUT: "macros.expander"
