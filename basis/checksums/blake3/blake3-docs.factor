USING: byte-arrays checksums help.markup help.syntax math sequences ;
IN: checksums.blake3

HELP: blake3
{ $class-description "BLAKE3 cryptographic hash function with the default 32-byte (256-bit) digest." } ;

HELP: blake3-xof
{ $class-description "BLAKE3 extendable-output function (XOF) producing a configurable number of output bytes." } ;

HELP: <blake3>
{ $values { "length" integer } { "blake3-xof" blake3-xof } }
{ $description "Constructs a BLAKE3 extendable-output checksum producing " { $snippet "length" } " bytes." } ;

HELP: blake3-keyed
{ $class-description "BLAKE3 keyed hash (MAC) using a 32-byte key." } ;

HELP: <blake3-keyed>
{ $values { "key" sequence } { "checksum" blake3-keyed } }
{ $description "Constructs a keyed BLAKE3 checksum using a 32-byte key, returning a 32-byte digest." } ;

HELP: <blake3-keyed-xof>
{ $values { "key" sequence } { "length" integer } { "checksum" blake3-keyed } }
{ $description "Constructs a keyed BLAKE3 extendable-output checksum using a 32-byte key, returning " { $snippet "length" } " bytes." } ;

HELP: blake3-derive-key
{ $class-description "BLAKE3 key derivation mode using a domain-separation context string." } ;

HELP: <blake3-derive-key>
{ $values { "context" sequence } { "checksum" blake3-derive-key } }
{ $description "Constructs a BLAKE3 key-derivation checksum for the given context string, returning 32 bytes." } ;

HELP: <blake3-derive-key-xof>
{ $values { "context" sequence } { "length" integer } { "checksum" blake3-derive-key } }
{ $description "Constructs a BLAKE3 key-derivation extendable-output checksum for the given context string, returning " { $snippet "length" } " bytes." } ;

ARTICLE: "checksums.blake3" "BLAKE3 checksum"
"The " { $vocab-link "checksums.blake3" } " vocabulary implements the BLAKE3 cryptographic hash function, supporting standard hashing, extendable output (XOF), 32-byte keyed hashing, and context-based key derivation using the " { $link checksum } " protocol."
{ $subsections
    blake3
    blake3-xof
    <blake3>
    blake3-keyed
    <blake3-keyed>
    <blake3-keyed-xof>
    blake3-derive-key
    <blake3-derive-key>
    <blake3-derive-key-xof>
} ;

ABOUT: "checksums.blake3"
