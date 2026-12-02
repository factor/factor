USING: checksums help.markup help.syntax math ;
IN: checksums.sha3

HELP: sha3-224
{ $class-description "NIST FIPS 202 SHA3-224 cryptographic hash function (28-byte digest)." } ;

HELP: sha3-256
{ $class-description "NIST FIPS 202 SHA3-256 cryptographic hash function (32-byte digest)." } ;

HELP: sha3-384
{ $class-description "NIST FIPS 202 SHA3-384 cryptographic hash function (48-byte digest)." } ;

HELP: sha3-512
{ $class-description "NIST FIPS 202 SHA3-512 cryptographic hash function (64-byte digest)." } ;

HELP: shake-128
{ $class-description "NIST FIPS 202 SHAKE128 extendable-output function (XOF) producing a configurable number of output bytes." } ;

HELP: <shake-128>
{ $values { "length" integer } { "shake-128" shake-128 } }
{ $description "Constructs a " { $link shake-128 } " extendable-output function producing " { $snippet "length" } " bytes." } ;

HELP: shake-256
{ $class-description "NIST FIPS 202 SHAKE256 extendable-output function (XOF) producing a configurable number of output bytes." } ;

HELP: <shake-256>
{ $values { "length" integer } { "shake-256" shake-256 } }
{ $description "Constructs a " { $link shake-256 } " extendable-output function producing " { $snippet "length" } " bytes." } ;

ARTICLE: "checksums.sha3" "SHA-3 and SHAKE checksums"
"The " { $vocab-link "checksums.sha3" } " vocabulary implements the NIST FIPS 202 SHA-3 family (" { $link sha3-224 } ", " { $link sha3-256 } ", " { $link sha3-384 } ", " { $link sha3-512 } ") and SHAKE extendable-output functions (" { $link shake-128 } ", " { $link shake-256 } ") using the " { $link checksum } " protocol."
{ $subsections
    sha3-224
    sha3-256
    sha3-384
    sha3-512
    shake-128
    <shake-128>
    shake-256
    <shake-256>
} ;

ABOUT: "checksums.sha3"
