USING: checksums help.markup help.syntax math ;
IN: checksums.murmur

HELP: murmur3-32
{ $class-description "MurmurHash3 32-bit (x86) checksum algorithm. Returns a 32-bit unsigned integer." } ;

HELP: <murmur3-32>
{ $values { "seed" integer } { "murmur3-32" murmur3-32 } }
{ $description "Constructs a " { $link murmur3-32 } " checksum with the given 32-bit seed." } ;

ARTICLE: "checksums.murmur" "MurmurHash checksum"
"MurmurHash is a non-cryptographic hash function suitable for general hash-based lookup, created by Austin Appleby in 2008."
{ $subsections
    murmur3-32
    <murmur3-32>
} ;

ABOUT: "checksums.murmur"
