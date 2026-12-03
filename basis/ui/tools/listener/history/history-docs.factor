USING: help.markup help.syntax io.styles ;
IN: ui.tools.listener.history

HELP: history-add
{ $values { "history" history } { "input" input } }
{ $description "Adds the current input to the history, if not already the most recent history element." } ;

ARTICLE: "ui.tools.listener.history" "UI listener input history persistence"
"The " { $vocab-link "ui.tools.listener.history" } " vocabulary implements persistent input history storage and retrieval for the UI listener using a history file."
{ $subsections
    history-add
} ;

ABOUT: "ui.tools.listener.history"
