USING: help.markup help.syntax ui.tools.common ;
IN: ui.tools.button-list

HELP: show-active-buttons-popup
{ $values { "tool" tool } }
{ $description "Displays a popup window for fuzzy selection of any labeled button in any window of the session." } ;

ARTICLE: "ui.tools.button-list" "Active clickable buttons popup"
"The " { $vocab-link "ui.tools.button-list" } " vocabulary tracks labelled clickable buttons per UI world and provides a popup list of active buttons."
{ $subsections
    show-active-buttons-popup
} ;

ABOUT: "ui.tools.button-list"
