USING: help.markup help.syntax ;
IN: io.encodings.utf7

HELP: utf7
{ $values { "utf7codec" utf7codec } }
{ $description "Encoding descriptor for UTF-7 encoding." } ;

HELP: utf7imap4
{ $values { "utf7codec" utf7codec } }
{ $description "Encoding descriptor for the encoding UTF-7 modified for IMAP (see RFC 3501 5.1.3)." } ;

ARTICLE: "io.encodings.utf7" "UTF-7 and IMAP UTF-7 encodings"
"The " { $vocab-link "io.encodings.utf7" } " vocabulary implements standard UTF-7 and IMAP modified UTF-7 character encodings."
{ $subsections
    utf7
    utf7imap4
} ;

ABOUT: "io.encodings.utf7"
