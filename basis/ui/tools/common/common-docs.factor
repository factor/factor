USING: classes help.markup help.syntax sequences ui.gadgets ;
IN: ui.tools.common

HELP: set-tool-dim
{ $values { "class" class } { "dim" sequence } }
{ $description "Sets the preferred dimensions for instances of the given tool gadget class." } ;

HELP: with-lines
{ $values { "track" gadget } }
{ $description "Lines are added to the track gadget to visually demarcate its children." } ;

ARTICLE: "ui.tools.common" "Common graphical developer tool utilities"
"The " { $vocab-link "ui.tools.common" } " vocabulary provides the base tool gadget class, persistent dimension tracking, and common scrolling utilities for graphical developer tools."
{ $subsections
    set-tool-dim
    with-lines
} ;

ABOUT: "ui.tools.common"
