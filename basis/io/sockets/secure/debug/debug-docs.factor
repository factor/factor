USING: help.markup help.syntax io.sockets.secure ;
IN: io.sockets.secure.debug

HELP: <test-secure-config>
{ $values { "config" secure-config } }
{ $description "A secure config only suitable for testing!" } ;

ARTICLE: "io.sockets.secure.debug" "Secure socket test configuration helpers"
"The " { $vocab-link "io.sockets.secure.debug" } " vocabulary provides test TLS configurations and context helpers using bundled OpenSSL test certificates."
{ $subsections
    <test-secure-config>
} ;

ABOUT: "io.sockets.secure.debug"
