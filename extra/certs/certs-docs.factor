USING: help.markup help.syntax ;
IN: certs

ARTICLE: "certs" "OpenSSL self-signed certificate generator"
"The " { $vocab-link "certs" } " vocabulary generates self-signed RSA SSL keys, certificate signing requests, and certificates by invoking the OpenSSL command-line tool. It can return the generated files as an association list or write them to a directory." ;

ABOUT: "certs"
