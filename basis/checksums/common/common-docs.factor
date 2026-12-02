USING: checksums help.markup help.syntax math sequences ;
IN: checksums.common

HELP: block-checksum
{ $class-description "Mixin for checksum algorithms that process input in fixed-size blocks." } ;

HELP: block-checksum-state
{ $class-description "Base class for incremental streaming state of block-based checksum algorithms." } ;

HELP: checksum-block
{ $values { "bytes" sequence } { "checksum-state" block-checksum-state } }
{ $description "Processes a single full block of input bytes into the checksum state." } ;

HELP: calculate-pad-length
{ $values { "length" integer } { "length'" integer } }
{ $description "Computes the number of zero padding bytes needed for a 64-byte Merkle-Damgard final block with an 8-byte length field." } ;

HELP: pad-last-block
{ $values { "bytes" sequence } { "big-endian?" "a boolean" } { "length" integer } { "blocks" sequence } }
{ $description "Applies Merkle-Damgard 0x80 + zero + 64-bit bit-length padding to the remaining bytes and splits them into 64-byte blocks." } ;

HELP: calculate-pad-length-128
{ $values { "length" integer } { "length'" integer } }
{ $description "Computes the number of zero padding bytes needed for a 128-byte Merkle-Damgard final block with a 16-byte length field." } ;

HELP: pad-last-block-128
{ $values { "bytes" sequence } { "big-endian?" "a boolean" } { "length" integer } { "blocks" sequence } }
{ $description "Applies Merkle-Damgard 0x80 + zero + 128-bit bit-length padding to the remaining bytes and splits them into 128-byte blocks." } ;

ARTICLE: "checksums.common" "Common block checksum utilities"
"The " { $vocab-link "checksums.common" } " vocabulary defines shared block-buffering and Merkle-Damgard padding helpers for block-oriented checksums."
{ $subsections
    block-checksum
    block-checksum-state
    checksum-block
    calculate-pad-length
    pad-last-block
    calculate-pad-length-128
    pad-last-block-128
} ;

ABOUT: "checksums.common"
