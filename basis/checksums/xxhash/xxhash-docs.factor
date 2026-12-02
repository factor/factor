USING: checksums help.markup help.syntax math ;
IN: checksums.xxhash

HELP: xxhash
{ $class-description "xxHash 32-bit (XXH32) checksum algorithm. Returns a 32-bit unsigned integer." } ;

HELP: <xxhash>
{ $values { "seed" integer } { "xxhash" xxhash } }
{ $description "Constructs an " { $link xxhash } " (XXH32) checksum with the given 32-bit seed." } ;

HELP: xxhash-64
{ $class-description "xxHash 64-bit (XXH64) checksum algorithm. Returns a 64-bit unsigned integer." } ;

HELP: <xxhash-64>
{ $values { "seed" integer } { "xxhash-64" xxhash-64 } }
{ $description "Constructs an " { $link xxhash-64 } " (XXH64) checksum with the given 64-bit seed." } ;

HELP: xxhash3-64
{ $class-description "XXH3 64-bit checksum algorithm. Returns a 64-bit unsigned integer." } ;

HELP: <xxhash3-64>
{ $values { "seed" integer } { "xxhash3-64" xxhash3-64 } }
{ $description "Constructs an " { $link xxhash3-64 } " checksum with the given 64-bit seed." } ;

HELP: xxhash3-128
{ $class-description "XXH3 128-bit (XXH128) checksum algorithm. Returns a 128-bit unsigned integer (" { $snippet "high64 << 64 | low64" } ")." } ;

HELP: <xxhash3-128>
{ $values { "seed" integer } { "xxhash3-128" xxhash3-128 } }
{ $description "Constructs an " { $link xxhash3-128 } " checksum with the given 64-bit seed." } ;

ARTICLE: "checksums.xxhash" "XxHash checksums"
"The " { $vocab-link "checksums.xxhash" } " vocabulary implements the XXH32, XXH64, XXH3-64, and XXH3-128 non-cryptographic hash functions using the " { $link checksum } " protocol."
{ $subsections
    xxhash
    <xxhash>
    xxhash-64
    <xxhash-64>
    xxhash3-64
    <xxhash3-64>
    xxhash3-128
    <xxhash3-128>
} ;

ABOUT: "checksums.xxhash"
