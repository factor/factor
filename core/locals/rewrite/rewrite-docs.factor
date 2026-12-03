! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax kernel locals.backend locals.errors
locals.types macros.expander math quotations sequences words ;
IN: locals.rewrite

HELP: rewrite-sugar*
{ $values { "obj" object } }
{ $description "Desugars a single AST element " { $snippet "obj" } " (expanding " { $link lambda } " and " { $link let } " forms, rewriting literals containing locals, and throwing " { $link >r/r>-in-lambda-error } " on explicit retain stack primitives), emitting output elements via " { $vocab-link "make" } "." } ;

HELP: (rewrite-sugar)
{ $values { "form" object } { "form'" quotation } }
{ $description "Applies " { $link rewrite-sugar* } " to " { $snippet "form" } " and collects the emitted elements into a quotation." } ;

HELP: quotation-rewrite
{ $values { "form" object } { "form'" quotation } }
{ $description "Desugars a quotation or " { $link lambda } " into a new quotation, turning lambda parameters into a leading " { $link multi-def } "." } ;

HELP: var-defs
{ $values { "vars" sequence } { "defs" quotation } }
{ $description "Converts a sequence of local variable words into a quotation containing a " { $link multi-def } ", or an empty quotation if " { $snippet "vars" } " is empty." } ;

HELP: rewrite-literal?
{ $values { "obj" object } { "?" boolean } }
{ $description "Tests whether " { $snippet "obj" } " is or contains any " { $link special } " local reference or " { $link tuple-template } " that requires rewriting into runtime construction code." } ;

HELP: rewrite-element
{ $values { "obj" object } }
{ $description "Emits code via " { $vocab-link "make" } " to construct " { $snippet "obj" } " at run time when it appears inside a literal containing locals. Throws " { $link let-form-in-literal-error } " for " { $link let } " forms and " { $link local-writer-in-literal-error } " for " { $link local-writer } " words." } ;

HELP: rewrite-elements
{ $values { "seq" sequence } }
{ $description "Applies " { $link rewrite-element } " to each element of " { $snippet "seq" } "." } ;

HELP: rewrite-sequence
{ $values { "seq" sequence } }
{ $description "Emits code via " { $vocab-link "make" } " to construct a sequence of the same class as " { $snippet "seq" } " from its rewritten elements." } ;

HELP: rewrite-wrapper
{ $values { "wrapper" wrapper } }
{ $description "Emits code via " { $vocab-link "make" } " to push or construct " { $snippet "wrapper" } ", rewriting its wrapped object with " { $link rewrite-element } " if it satisfies " { $link rewrite-literal? } "." } ;

HELP: rewrite-closures*
{ $values { "obj" object } }
{ $description "Processes a single element during closure conversion, lifting free variables of nested quotations into curried " { $link quote } " parameters and converting each nested quotation to retain stack code with " { $link point-free } "." } ;

HELP: (rewrite-closures)
{ $values { "form" sequence } { "form'" quotation } }
{ $description "Applies " { $link rewrite-closures* } " to each element of " { $snippet "form" } " and collects the result into a quotation." } ;

HELP: rewrite-closures
{ $values { "form" object } { "form'" quotation } }
{ $description "Runs the complete locals rewriting pipeline on " { $snippet "form" } ": macro expansion (" { $link expand-macros } "), desugaring (" { $link (rewrite-sugar) } "), closure conversion (" { $link (rewrite-closures) } "), and retain stack lowering (" { $link point-free } ")." } ;

HELP: defs-vars*
{ $values
    { "seq" sequence }
    { "form" object }
    { "seq'" sequence }
}
{ $description "Appends any local variables defined within " { $snippet "form" } " to " { $snippet "seq" } "." } ;

HELP: defs-vars
{ $values { "form" sequence } { "vars" sequence } }
{ $description "Outputs the unique local variables defined within " { $snippet "form" } "." } ;

HELP: uses-vars*
{ $values
    { "seq" sequence }
    { "form" object }
    { "seq'" sequence }
}
{ $description "Appends any local variables read or written within " { $snippet "form" } " to " { $snippet "seq" } "." } ;

HELP: uses-vars
{ $values { "form" sequence } { "vars" sequence } }
{ $description "Outputs the unique local variables referenced (read or written) within " { $snippet "form" } "." } ;

HELP: free-vars
{ $values { "form" sequence } { "seq" sequence } }
{ $description "Outputs the local variables used in " { $snippet "form" } " that are not defined within " { $snippet "form" } "." } ;

HELP: local-index
{ $values
    { "args" sequence }
    { "obj" object }
    { "n" integer }
}
{ $description "Finds the zero-based index of the local variable " { $snippet "obj" } " in the active bindings sequence " { $snippet "args" } ", throwing " { $link bad-local } " if it is not found." } ;

HELP: read-local-quot
{ $values
    { "args" sequence }
    { "obj" object }
    { "quot" quotation }
}
{ $description "Outputs a quotation calling " { $link get-local } " with the negated " { $link local-index } " of " { $snippet "obj" } " in " { $snippet "args" } "." } ;

HELP: localize
{ $values
    { "args" sequence }
    { "obj" object }
    { "quot" quotation }
}
{ $description "Translates an element " { $snippet "obj" } " given the current sequence of bound locals " { $snippet "args" } ", updating " { $snippet "args" } " for new bindings and outputting the replacement quotation using " { $vocab-link "locals.backend" } " words." } ;

HELP: drop-locals-quot
{ $values { "args" sequence } }
{ $description "If " { $snippet "args" } " is non-empty, emits code via " { $vocab-link "make" } " to drop all bound locals from the retain stack using " { $link drop-locals } "." } ;

HELP: point-free
{ $values { "quot" quotation } { "newquot" quotation } }
{ $description "Rewrites local variable bindings and references within a single quotation into retain stack operations via " { $link localize } ", appending " { $link drop-locals-quot } " at the end." } ;

ARTICLE: "locals.rewrite" "Rewriting locals to closures and retain stack code"
"The " { $vocab-link "locals.rewrite" } " vocabulary implements the compiler transformation pass that turns parsed lexical variable forms into ordinary Factor quotations using closures and retain stack primitives."
$nl
"Top-level entry point:"
{ $subsections rewrite-closures }
"Step 1: Desugaring lambdas, lets, and literals containing locals:"
{ $subsections
    (rewrite-sugar)
    rewrite-sugar*
    quotation-rewrite
    var-defs
    rewrite-literal?
    rewrite-element
    rewrite-elements
    rewrite-sequence
    rewrite-wrapper
}
"Step 2: Free variable analysis and closure conversion:"
{ $subsections
    (rewrite-closures)
    rewrite-closures*
    defs-vars
    defs-vars*
    uses-vars
    uses-vars*
    free-vars
}
"Step 3: Lowering local accesses to retain stack operations:"
{ $subsections
    point-free
    localize
    local-index
    read-local-quot
    drop-locals-quot
} ;

ABOUT: "locals.rewrite"
