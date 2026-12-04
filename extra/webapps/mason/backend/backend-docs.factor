USING: help.markup help.syntax ;
IN: webapps.mason.backend

HELP: builder
{ $class-description "The db table that keeps track of the build status of all build machines." }
{ $see-also all-builders } ;

ARTICLE: "webapps.mason.backend" "Mason web application database backend"
"The " { $vocab-link "webapps.mason.backend" } " vocabulary defines the database schema, builder tuple models, and status constants for the Mason build farm web application." ;

ABOUT: "webapps.mason.backend"
