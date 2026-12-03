USING: help.markup help.syntax ;
IN: ui.backend

HELP: stop-event-loop
{ $description "Called by the UI to tell the backend to stop itself. Only needed by the GTK backend that otherwise gets stuck in 'gtk_main'." } ;

ARTICLE: "ui.backend" "UI backend hook protocol"
"The " { $vocab-link "ui.backend" } " vocabulary defines the UI backend variable, window lifecycle hooks, OpenGL context operations, and event loop control."
{ $subsections
    stop-event-loop
} ;

ABOUT: "ui.backend"
