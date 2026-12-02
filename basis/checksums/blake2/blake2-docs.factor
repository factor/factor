USING: checksums help.markup help.syntax math sequences ;
IN: checksums.blake2

HELP: blake2b
{ $class-description "RFC 7693 BLAKE2b cryptographic hash function with the default 64-byte (512-bit) digest." } ;

HELP: blake2s
{ $class-description "RFC 7693 BLAKE2s cryptographic hash function with the default 32-byte (256-bit) digest." } ;

HELP: blake2b-config
{ $class-description "Parameterized RFC 7693 BLAKE2b checksum supporting configurable digest length (1..64 bytes) and optional MAC key (0..64 bytes)." } ;

HELP: blake2s-config
{ $class-description "Parameterized RFC 7693 BLAKE2s checksum supporting configurable digest length (1..32 bytes) and optional MAC key (0..32 bytes)." } ;

HELP: <blake2b>
{ $values { "digest-length" integer } { "checksum" blake2b-config } }
{ $description "Constructs an unkeyed BLAKE2b checksum producing " { $snippet "digest-length" } " bytes (1..64)." } ;

HELP: <blake2b-keyed>
{ $values { "digest-length" integer } { "key" sequence } { "checksum" blake2b-config } }
{ $description "Constructs a keyed BLAKE2b checksum producing " { $snippet "digest-length" } " bytes (1..64) with a key of 0..64 bytes." } ;

HELP: <blake2s>
{ $values { "digest-length" integer } { "checksum" blake2s-config } }
{ $description "Constructs an unkeyed BLAKE2s checksum producing " { $snippet "digest-length" } " bytes (1..32)." } ;

HELP: <blake2s-keyed>
{ $values { "digest-length" integer } { "key" sequence } { "checksum" blake2s-config } }
{ $description "Constructs a keyed BLAKE2s checksum producing " { $snippet "digest-length" } " bytes (1..32) with a key of 0..32 bytes." } ;

ARTICLE: "checksums.blake2" "BLAKE2 checksums"
"The " { $vocab-link "checksums.blake2" } " vocabulary implements RFC 7693 BLAKE2b and BLAKE2s cryptographic hashes (including variable digest sizes and keyed hashing) using the " { $link checksum } " protocol."
{ $subsections
    blake2b
    blake2b-config
    <blake2b>
    <blake2b-keyed>
    blake2s
    blake2s-config
    <blake2s>
    <blake2s-keyed>
} ;

ABOUT: "checksums.blake2"
