USING: checksums help.markup help.syntax ;
IN: checksums.sha

HELP: sha
{ $class-description "Mixin class for the SHA-1 and SHA-2 cryptographic hash algorithms." } ;

HELP: sha1
{ $class-description "SHA-1 (160-bit) cryptographic hash algorithm. Considered insecure for collision resistance." } ;

HELP: sha-224
{ $class-description "SHA-224 (224-bit) cryptographic hash algorithm (FIPS 180-4)." } ;

HELP: sha-256
{ $class-description "SHA-256 (256-bit) cryptographic hash algorithm (FIPS 180-4)." } ;

HELP: sha-384
{ $class-description "SHA-384 (384-bit) cryptographic hash algorithm (FIPS 180-4)." } ;

HELP: sha-512
{ $class-description "SHA-512 (512-bit) cryptographic hash algorithm (FIPS 180-4)." } ;

HELP: sha-512/224
{ $class-description "SHA-512/224 (224-bit) truncated SHA-512 cryptographic hash algorithm (FIPS 180-4)." } ;

HELP: sha-512/256
{ $class-description "SHA-512/256 (256-bit) truncated SHA-512 cryptographic hash algorithm (FIPS 180-4)." } ;

ARTICLE: "checksums.sha" "SHA-1 and SHA-2 checksums"
"The SHA family of checksum algorithms are cryptographic one-way hashes implementing the " { $link checksum } " protocol. SHA-1 is considered insecure for collision resistance, while SHA-2 is widely used for cryptographic integrity." $nl
"SHA-2 checksums:"
{ $subsections
    sha-224
    sha-256
    sha-384
    sha-512
    sha-512/224
    sha-512/256
}
"SHA-1 checksum:"
{ $subsections sha1 }
"Mixin class:"
{ $subsections sha } ;

ABOUT: "checksums.sha"
