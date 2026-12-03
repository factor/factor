USING: byte-arrays help.markup help.syntax kernel math ;
IN: checksums.crc32

HELP: crc32
{ $class-description "The CRC32 checksum algorithm." } ;

HELP: crc32-polynomial
{ $description "The reversed IEEE 802.3 CRC32 generator polynomial (" { $snippet "0xedb88320" } ")." } ;

HELP: crc32-table
{ $description "A precomputed 256-entry lookup table of 32-bit CRC32 values generated from " { $link crc32-polynomial } "." } ;

HELP: (crc32)
{ $values { "crc" integer } { "ch" integer } }
{ $description "Updates the running 32-bit CRC value " { $snippet "crc" } " with the next byte " { $snippet "ch" } " using " { $link crc32-table } "." } ;

HELP: init-crc32
{ $values { "input" object } { "checksum" object } { "x" integer } { "y" integer } }
{ $description "Drops " { $snippet "checksum" } " and pushes the initial CRC32 accumulator and final XOR mask (" { $snippet "0xffffffff" } ") beneath " { $snippet "input" } "." } ;

HELP: finish-crc32
{ $values { "x" integer } { "y" integer } { "bytes" byte-array } }
{ $description "Applies the final bitwise XOR between " { $snippet "x" } " and " { $snippet "y" } " and encodes the resulting 32-bit CRC as a 4-byte big-endian " { $link byte-array } "." } ;

ARTICLE: "checksums.crc32" "CRC32 checksum"
"The CRC32 checksum algorithm provides a quick but unreliable way to detect changes in data."
{ $subsections crc32 }
"Low-level implementation constants and helpers:"
{ $subsections
    crc32-polynomial
    crc32-table
    init-crc32
    (crc32)
    finish-crc32
} ;

ABOUT: "checksums.crc32"
