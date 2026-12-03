USING: help.syntax help.markup ;
IN: core-foundation.bundles

HELP: <CFBundle>
{ $values { "string" "a pathname string" } { "bundle" "a " { $snippet "CFBundle" } } }
{ $description "Creates a new " { $snippet "CFBundle" } "." } ;

HELP: load-framework
{ $values { "name" "a pathname string" } }
{ $description "Loads a Core Foundation framework." } ;

ARTICLE: "core-foundation.bundles" "Core Foundation bundle wrapper"
"The " { $vocab-link "core-foundation.bundles" } " vocabulary provides a wrapper and FFI bindings for the Core Foundation CFBundle type and framework loading."
{ $subsections
    <CFBundle>
    load-framework
} ;

ABOUT: "core-foundation.bundles"
