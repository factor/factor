USING: help.syntax help.markup ;
IN: core-foundation.urls

HELP: <CFFileSystemURL>
{ $values { "string" "a pathname string" } { "dir?" "a boolean indicating if the pathname is a directory" } { "url" "a " { $snippet "CFURL" } } }
{ $description "Creates a new " { $snippet "CFURL" } " pointing to the given local pathname." } ;

HELP: <CFURL>
{ $values { "string" "a URL string" } { "url" "a " { $snippet "CFURL" } } }
{ $description "Creates a new " { $snippet "CFURL" } "." } ;

ARTICLE: "core-foundation.urls" "Core Foundation URL wrapper"
"The " { $vocab-link "core-foundation.urls" } " vocabulary provides FFI bindings and wrapper words for creating Core Foundation CFURL references from URLs and POSIX file paths."
{ $subsections
    <CFFileSystemURL>
    <CFURL>
} ;

ABOUT: "core-foundation.urls"
