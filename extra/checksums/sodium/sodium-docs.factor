USING: help.markup help.syntax ;
IN: checksums.sodium

ARTICLE: "checksums.sodium" "Sodium cryptographic checksum implementation"
"The " { $vocab-link "checksums.sodium" } " vocabulary implements Factor's block checksum protocol using the default generic hash function from the Sodium cryptographic library. It wraps Sodium's streaming hash state and secure memory allocation routines." ;

ABOUT: "checksums.sodium"
