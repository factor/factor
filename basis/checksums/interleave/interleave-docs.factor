USING: checksums help.markup help.syntax sequences ;
IN: checksums.interleave

HELP: seq>2seq
{ $values { "seq" sequence } { "seq1" sequence } { "seq2" sequence } }
{ $description "Splits " { $snippet "seq" } " into two sequences containing its even-indexed and odd-indexed elements, preserving the sequence type." } ;

HELP: 2seq>seq
{ $values { "seq1" sequence } { "seq2" sequence } { "seq" sequence } }
{ $description "Interleaves elements from " { $snippet "seq1" } " and " { $snippet "seq2" } " into a single sequence." } ;

HELP: interleaved-checksum
{ $values { "bytes" sequence } { "checksum" checksum } { "seq" sequence } }
{ $description "Computes an interleaved checksum (as used by SRP-6a's " { $snippet "SHA_Interleave" } ") by stripping leading zero bytes, ensuring even length, hashing the even- and odd-indexed byte streams separately, and interleaving the two digests." } ;

ARTICLE: "checksums.interleave" "Interleaved checksums"
"The " { $vocab-link "checksums.interleave" } " vocabulary implements interleaved hashing (such as SRP-6a " { $snippet "SHA_Interleave" } ")."
{ $subsections
    seq>2seq
    2seq>seq
    interleaved-checksum
} ;

ABOUT: "checksums.interleave"
