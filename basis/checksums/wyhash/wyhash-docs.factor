USING: checksums help.markup help.syntax math ;
IN: checksums.wyhash

HELP: wyhash
{ $class-description "Default wyhash 64-bit non-cryptographic checksum algorithm (a subclass of " { $link wyhash-final4 } "). Returns a 64-bit unsigned integer." } ;

HELP: <wyhash>
{ $values { "seed" integer } { "wyhash" wyhash } }
{ $description "Constructs a " { $link wyhash } " (final4) checksum with the given 64-bit seed." } ;

HELP: wyhash-final2
{ $class-description "wyhash final2 64-bit non-cryptographic checksum algorithm. Returns a 64-bit unsigned integer." } ;

HELP: <wyhash-final2>
{ $values { "seed" integer } { "wyhash-final2" wyhash-final2 } }
{ $description "Constructs a " { $link wyhash-final2 } " checksum with the given 64-bit seed." } ;

HELP: wyhash-final3
{ $class-description "wyhash final3 64-bit non-cryptographic checksum algorithm. Returns a 64-bit unsigned integer." } ;

HELP: <wyhash-final3>
{ $values { "seed" integer } { "wyhash-final3" wyhash-final3 } }
{ $description "Constructs a " { $link wyhash-final3 } " checksum with the given 64-bit seed." } ;

HELP: wyhash-final4
{ $class-description "wyhash final4 64-bit non-cryptographic checksum algorithm. Returns a 64-bit unsigned integer." } ;

HELP: <wyhash-final4>
{ $values { "seed" integer } { "wyhash-final4" wyhash-final4 } }
{ $description "Constructs a " { $link wyhash-final4 } " checksum with the given 64-bit seed." } ;

ARTICLE: "checksums.wyhash" "Wyhash checksum"
"The " { $vocab-link "checksums.wyhash" } " vocabulary implements the wyhash 64-bit non-cryptographic hash function (final2, final3, and final4, with " { $link wyhash } " defaulting to final4) using the " { $link checksum } " protocol."
{ $subsections
    wyhash
    <wyhash>
    wyhash-final2
    <wyhash-final2>
    wyhash-final3
    <wyhash-final3>
    wyhash-final4
    <wyhash-final4>
} ;

ABOUT: "checksums.wyhash"
