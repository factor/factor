USING: furnace.actions help.markup help.syntax ;
IN: webapps.mason.status-update

HELP: <status-update-action>
{ $values { "action" action } }
{ $description "The mason server receives updates from the build machines on this url." } ;

ARTICLE: "webapps.mason.status-update" "Mason builder status update handlers"
"The " { $vocab-link "webapps.mason.status-update" } " vocabulary implements handlers for updating Mason build farm builder records, heartbeat runs, and benchmark results in the backend database." ;

ABOUT: "webapps.mason.status-update"
