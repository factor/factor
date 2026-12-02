USING: checksums help.markup help.syntax ;
IN: checksums.adler-32

HELP: adler-32
{ $class-description "The Adler-32 checksum algorithm (RFC 1950). Returns a 32-bit unsigned integer." } ;

ARTICLE: "checksums.adler-32" "Adler-32 checksum"
"The " { $vocab-link "checksums.adler-32" } " vocabulary implements the Adler-32 checksum algorithm (RFC 1950), used in zlib, using the " { $link checksum } " protocol with incremental streaming support."
{ $subsections adler-32 } ;

ABOUT: "checksums.adler-32"
