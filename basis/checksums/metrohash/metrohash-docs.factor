USING: checksums help.markup help.syntax math ;
IN: checksums.metrohash

HELP: metrohash-64
{ $class-description "MetroHash 64-bit checksum algorithm. Returns a 64-bit unsigned integer." } ;

HELP: <metrohash-64>
{ $values { "seed" integer } { "metrohash-64" metrohash-64 } }
{ $description "Constructs a " { $link metrohash-64 } " checksum with the given seed." } ;

HELP: metrohash-128
{ $class-description "MetroHash 128-bit checksum algorithm. Returns a 128-bit unsigned integer (" { $snippet "v0 << 64 | v1" } ")." } ;

HELP: <metrohash-128>
{ $values { "seed" integer } { "metrohash-128" metrohash-128 } }
{ $description "Constructs a " { $link metrohash-128 } " checksum with the given seed." } ;

ARTICLE: "checksums.metrohash" "MetroHash checksum"
"MetroHash is a set of non-cryptographic hash functions implementing the " { $link checksum } " protocol with incremental streaming support."
{ $subsections
    metrohash-64
    <metrohash-64>
    metrohash-128
    <metrohash-128>
} ;

ABOUT: "checksums.metrohash"
