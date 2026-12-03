USING: help.markup help.syntax math sequences strings ;
IN: io.encodings.utf8

HELP: utf8
{ $class-description "Encoding descriptor for UTF-8 encoding." } ;

HELP: utf8-bom
{ $values { "utf8-bom" utf8-bom } }
{ $description "Creates a new " { $link utf8-bom } " encoding descriptor instance." }
{ $class-description "Encoding descriptor for UTF-8 with a byte order mark (BOM). When decoding, a leading BOM is skipped if present; when encoding, a UTF-8 BOM (" { $snippet "B{ 0xef 0xbb 0xbf }" } ") is written at the beginning of the stream." }
{ $slots
    { "bom?" "a boolean flag indicating whether the initial byte order mark has already been checked" }
} ;

HELP: code-point-length
{ $values { "n" "a Unicode code point" } { "x" integer } }
{ $description "Outputs the number of bytes (from 1 to 4) required to encode the Unicode code point " { $snippet "n" } " in UTF-8." } ;

HELP: code-point-offsets
{ $values { "string" string } { "indices" sequence } }
{ $description "Outputs a sequence of UTF-8 byte offsets for each code point boundary in " { $snippet "string" } ", starting at 0 and ending with the total UTF-8 byte length." } ;

HELP: utf8-index>
{ $values { "n" integer } { "string" string } { "n'" integer } }
{ $description "Converts a UTF-8 byte offset " { $snippet "n" } " into the corresponding code point index in " { $snippet "string" } "." } ;

HELP: >utf8-index
{ $values { "n" integer } { "string" string } { "n'" integer } }
{ $description "Converts a code point index " { $snippet "n" } " in " { $snippet "string" } " into the corresponding UTF-8 byte offset." } ;

{ utf8-index> >utf8-index } related-words

ARTICLE: "io.encodings.utf8" "UTF-8 encoding"
"UTF-8 is a variable-width encoding. 7-bit ASCII characters are encoded as single bytes, and other Unicode code points are encoded as 2 to 4 byte sequences."
{ $subsections utf8 }
"While not generally recommended, UTF-8 can have a Byte-Order-Mark (BOM) inserted at the beginning of a stream. We provide an encoding that will optionally skip the BOM, as well as insert the BOM when encoding."
{ $subsections utf8-bom }
"UTF-8 code point lengths and byte index conversion:"
{ $subsections
    code-point-length
    code-point-offsets
    utf8-index>
    >utf8-index
} ;

ABOUT: "io.encodings.utf8"
