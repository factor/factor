USING: help.markup help.syntax kernel ui.gadgets
ui.gadgets.buttons ;
IN: ui.gadgets.toolbar

HELP: <toolbar>
{ $values { "target" object } { "toolbar" gadget } }
{ $description "Creates a row of " { $link <command-button> } " gadgets invoking commands on " { $snippet "target" } ". The commands are taken from the " { $snippet "\"toolbar\"" } " command group of the " { $snippet "target" } "'s class." } ;

ARTICLE: "ui.gadgets.toolbar" "UI toolbar gadget implementation"
"The " { $vocab-link "ui.gadgets.toolbar" } " vocabulary implements themed toolbar gadgets that arrange command buttons horizontally side-by-side."
{ $subsections
    <toolbar>
} ;

ABOUT: "ui.gadgets.toolbar"
