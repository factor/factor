USING: help.markup help.syntax kernel ;
IN: ui.event-loop

HELP: event-loop?
{ $values { "?" boolean } }
{ $description { $link t } " if there are active windows." } ;

ARTICLE: "ui.event-loop" "UI event loop mechanism"
"The " { $vocab-link "ui.event-loop" } " vocabulary implements the UI event loop and defines the do-events backend hook for processing events."
{ $subsections
    event-loop?
} ;

ABOUT: "ui.event-loop"
