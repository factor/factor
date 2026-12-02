USING: checksums help.markup help.syntax math ;
IN: checksums.superfast

HELP: superfast
{ $class-description "SuperFastHash 32-bit checksum algorithm. Returns a 32-bit unsigned integer." } ;

HELP: <superfast>
{ $values { "seed" integer } { "superfast" superfast } }
{ $description "Constructs a " { $link superfast } " checksum with the given initial 32-bit hash seed. Note that Paul Hsieh's reference C function initializes the hash to the input length." } ;

ARTICLE: "checksums.superfast" "SuperFastHash checksum"
"SuperFastHash is a hash, created by Paul Hsieh. For more information see: "
{ $url "http://www.azillionmonkeys.com/qed/hash.html" }
{ $subsections
    superfast
    <superfast>
} ;

ABOUT: "checksums.superfast"
