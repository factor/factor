USING: compiler.tree help.markup help.syntax sequences words ;
IN: stack-checker.inlining

HELP: inline-recursive-word
{ $values { "word" word } }
{ $description "Emits an " { $link #recursive } " SSA node for a call to the given inline recursive word. Effect inference tracks the stack depth accessed by the body, excluding untouched values carried through the node. Known values in this untouched prefix are preserved when inference returns to the caller." } ;

HELP: prepare-stack
{ $values { "word" word } { "enter-in" sequence } { "enter-out" sequence } }
{ $description "Called when an inline recursive word is compiled." } ;

ARTICLE: "stack-checker.inlining" "Stack effect inference for inline words"
"The " { $vocab-link "stack-checker.inlining" } " vocabulary handles stack effect inference for inline words and inline recursive words in the stack checker."
{ $subsections
    inline-recursive-word
    prepare-stack
} ;

ABOUT: "stack-checker.inlining"
