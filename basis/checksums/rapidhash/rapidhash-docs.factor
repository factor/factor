USING: checksums help.markup help.syntax math ;
IN: checksums.rapidhash

HELP: rapidhash
{ $class-description "rapidhash (v3) 64-bit non-cryptographic checksum algorithm, the official successor to wyhash. Returns a 64-bit unsigned integer." } ;

HELP: <rapidhash>
{ $values { "seed" integer } { "rapidhash" rapidhash } }
{ $description "Constructs a " { $link rapidhash } " checksum with the given 64-bit seed (use 0 for the default seed)." } ;

ARTICLE: "checksums.rapidhash" "Rapidhash checksum"
"The " { $vocab-link "checksums.rapidhash" } " vocabulary implements the rapidhash (v3) 64-bit non-cryptographic hash function using the " { $link checksum } " protocol."
{ $subsections
    rapidhash
    <rapidhash>
} ;

ABOUT: "checksums.rapidhash"
