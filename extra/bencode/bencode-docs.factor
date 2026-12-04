USING: help.markup help.syntax kernel strings ;
IN: bencode

HELP: >bencode
{ $values { "obj" object } { "bencode" string } }
{ $description "Encodes an object using the bencode algorithm." } ;

HELP: bencode>
{ $values { "bencode" string } { "obj" object } }
{ $description "Decodes exactly one object using the bencode algorithm. Throws an error if the input contains trailing data." } ;

ARTICLE: "bencode" "Bencode data serialization support"
"The " { $vocab-link "bencode" } " vocabulary implements bencoding serialization and parsing for integers, strings, byte arrays, sequences, and associative maps." ;

ABOUT: "bencode"
