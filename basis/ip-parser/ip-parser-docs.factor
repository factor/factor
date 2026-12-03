USING: byte-arrays help.markup help.syntax strings ;
IN: ip-parser

HELP: parse-ipv4
{ $values { "str" string } { "byte-array" byte-array } }
{ $description "Parses an IP string that may not have all four address components specified, following these rules:" $nl
    { $table
        { { $snippet "A" } { $snippet "0.0.0.A" } }
        { { $snippet "A.D" } { $snippet "A.0.0.D" } }
        { { $snippet "A.B.D" } { $snippet "A.B.0.D" } }
        { { $snippet "A.B.C.D" } { $snippet "A.B.C.D" } }
    }
    $nl
    "In addition, this supports components specified as decimal, octal, hexadecimal, and mixed representations, as well as components specified larger than 255 by carry propagation."
} ;

HELP: normalize-ipv4
{ $values { "str" string } { "newstr" string } }
{ $description "Normalizes an IP string that may not have all four address components specified, using the rules implemented by " { $link parse-ipv4 } "."
} ;

ARTICLE: "ip-parser" "IPv4 and IPv6 address parser"
"The " { $vocab-link "ip-parser" } " vocabulary parses and normalizes IPv4 and IPv6 addresses, handling octal and multi-byte numeric components."
{ $subsections
    parse-ipv4
    normalize-ipv4
} ;

ABOUT: "ip-parser"
