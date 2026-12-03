! Copyright (C) 2010 John Benediktsson
! See https://factorcode.org/license.txt for BSD license

USING: help.syntax help.markup ntp ntp.private strings ;

IN: ntp

HELP: <ntp>
{ $values { "host" string } { "ntp" ntp } }
{ $description
    "Requests the time from the specified NTP time server."
} ;

ARTICLE: "ntp" "Network Time Protocol client"
"The " { $vocab-link "ntp" } " vocabulary implements a client for querying Network Time Protocol servers and decoding NTP timestamps and status fields."
{ $subsections
    <ntp>
} ;

ABOUT: "ntp"
