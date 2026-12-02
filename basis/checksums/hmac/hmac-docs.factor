USING: checksums help.markup help.syntax io sequences ;
IN: checksums.hmac

HELP: hmac-bytes
{ $values { "seq" sequence } { "key" sequence } { "checksum" checksum } { "value" "a byte array" } }
{ $description "Computes the RFC 2104 HMAC of " { $snippet "seq" } " using " { $snippet "key" } " and the given block " { $snippet "checksum" } "." } ;

HELP: hmac-stream
{ $values { "stream" "an input stream" } { "key" sequence } { "checksum" checksum } { "value" "a byte array" } }
{ $description "Computes the RFC 2104 HMAC of bytes read from " { $snippet "stream" } " using " { $snippet "key" } " and the given block " { $snippet "checksum" } "." } ;

HELP: hmac-file
{ $values { "path" "a pathname string" } { "key" sequence } { "checksum" checksum } { "value" "a byte array" } }
{ $description "Computes the RFC 2104 HMAC of the contents of the file at " { $snippet "path" } "." } ;

HELP: hmac-verify
{ $values { "seq" sequence } { "key" sequence } { "checksum" checksum } { "expected" sequence } { "?" "a boolean" } }
{ $description "Computes the HMAC of " { $snippet "seq" } " and compares it to " { $snippet "expected" } " in constant time." } ;

ARTICLE: "checksums.hmac" "HMAC message authentication"
"The " { $vocab-link "checksums.hmac" } " vocabulary implements Keyed-Hashing for Message Authentication (RFC 2104) over any block-based " { $link checksum } " (including pure-Factor and OpenSSL digests)."
{ $subsections
    hmac-bytes
    hmac-stream
    hmac-file
    hmac-verify
} ;

ABOUT: "checksums.hmac"
