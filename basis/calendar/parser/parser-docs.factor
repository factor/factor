USING: calendar help.markup help.syntax kernel strings ;
IN: calendar.parser

HELP: cookie-string>timestamp
{ $values { "str" string } { "timestamp" { $maybe timestamp } } }
{ $description "Parses a cookie expiration date. Legacy hyphenated and asctime-style dates without a timezone are interpreted as GMT. An explicit timezone is preserved. Returns " { $link f } " if the date cannot be parsed." } ;

ARTICLE: "calendar.parser" "Date and time string parsing"
"The " { $vocab-link "calendar.parser" } " vocabulary provides words for parsing formatted date, time, and RFC 3339 or cookie timestamp strings."
{ $subsections
    cookie-string>timestamp
} ;

ABOUT: "calendar.parser"
