
USING: help.markup help.syntax ui.baseline-alignment ui.gadgets ;
IN: ui.baseline-alignment

HELP: aligned-gadget
{ $class-description "A " { $link gadget } " that adds the following slots:"
    { $slots
        { "baseline" { "a cached value for " { $link baseline } "; do not read or write this slot directly." } }
        { "cap-height" { "a cached value for " { $link cap-height } "; do not read or write this slot directly." } }
    }
} ;

ARTICLE: "ui.baseline-alignment" "UI gadget baseline alignment"
"The " { $vocab-link "ui.baseline-alignment" } " vocabulary provides the aligned-gadget tuple and generic words for computing baseline and cap-height metrics on UI gadgets." ;

ABOUT: "ui.baseline-alignment"
