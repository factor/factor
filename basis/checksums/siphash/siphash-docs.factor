USING: checksums help.markup help.syntax math sequences ;
IN: checksums.siphash

HELP: siphash
{ $class-description "SipHash-c-d keyed 64-bit pseudorandom function (PRF) using a 16-byte key, returning a 64-bit unsigned integer." } ;

HELP: <siphash>
{ $values { "key" sequence } { "c" integer } { "d" integer } { "siphash" siphash } }
{ $description "Constructs a SipHash-c-d checksum with a 16-byte key, " { $snippet "c" } " compression rounds, and " { $snippet "d" } " finalization rounds." } ;

HELP: <siphash-2-4>
{ $values { "key" sequence } { "siphash" siphash } }
{ $description "Constructs a SipHash-2-4 checksum with the given 16-byte key." } ;

HELP: <siphash-1-3>
{ $values { "key" sequence } { "siphash" siphash } }
{ $description "Constructs a SipHash-1-3 checksum with the given 16-byte key." } ;

ARTICLE: "checksums.siphash" "SipHash checksums"
"The " { $vocab-link "checksums.siphash" } " vocabulary implements SipHash-2-4 and SipHash-1-3 keyed 64-bit pseudorandom functions (Aumasson & Bernstein) using the " { $link checksum } " protocol."
{ $subsections
    siphash
    <siphash>
    <siphash-2-4>
    <siphash-1-3>
} ;

ABOUT: "checksums.siphash"
