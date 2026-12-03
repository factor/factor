USING: help.syntax help.markup io byte-arrays quotations ;
IN: io.streams.byte-array

ABOUT: "io.streams.byte-array"

ARTICLE: "io.streams.byte-array" "Byte-array streams"
"Byte array streams:"
{ $subsections
    byte-reader
    <byte-reader>
    <byte-writer>
}
"Utility combinators:"
{ $subsections
    with-byte-reader
    with-byte-writer
} ;

HELP: byte-reader
{ $class-description "A seekable binary input stream that reads bytes sequentially from an underlying " { $link byte-array } "." }
{ $slots
    { "underlying" { "the underlying " { $link byte-array } " being read from" } }
    { "i" "the current byte offset in the underlying byte array" }
} ;

HELP: <byte-reader>
{ $values { "byte-array" byte-array }
    { "encoding" "an encoding descriptor" }
    { "stream" "a new byte reader" } }
{ $description "Creates an input stream reading from a byte array using an encoding." } ;

HELP: <byte-writer>
{ $values { "encoding" "an encoding descriptor" }
    { "stream" "a new byte writer" } }
{ $description "Creates an output stream writing data to a byte array using an encoding." } ;

HELP: with-byte-reader
{ $values { "byte-array" byte-array }
    { "encoding" "an encoding descriptor" }
    { "quot" quotation } }
{ $description "Calls the quotation in a new dynamic scope with " { $link input-stream } " rebound to an input stream for reading from a byte array using an encoding." } ;

HELP: with-byte-writer
{ $values { "encoding" "an encoding descriptor" }
    { "quot" quotation }
    { "byte-array" byte-array } }
{ $description "Calls the quotation in a new dynamic scope with " { $link output-stream } " rebound to an output stream writing data to a byte array using an encoding." } ;
