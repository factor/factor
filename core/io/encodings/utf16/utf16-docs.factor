! Copyright (C) 2008 Daniel Ehrenberg
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax ;
IN: io.encodings.utf16

ARTICLE: "io.encodings.utf16" "UTF-16 encoding"
"The UTF-16 encoding is a variable-width encoding. Unicode code points are encoded as 2 or 4 byte sequences. There are four encoding descriptor classes for working with UTF-16, depending on endianness or the presence of a BOM:"
{ $subsections
    utf16
    utf16le
    utf16be
    utf16n
}
"Endianness helper and error condition:"
{ $subsections
    choose-utf16-endian
    missing-bom
} ;

ABOUT: "io.encodings.utf16"

HELP: utf16le
{ $class-description "The encoding descriptor for UTF-16LE, that is, UTF-16 in little endian, without a byte order mark. Streams can be made which read or write wth this encoding." }
{ $see-also "encodings-introduction" } ;

HELP: utf16be
{ $class-description "The encoding descriptor for UTF-16BE, that is, UTF-16 in big endian, without a byte order mark. Streams can be made which read or write wth this encoding." }
{ $see-also "encodings-introduction" } ;

HELP: utf16
{ $class-description "The encoding descriptor for UTF-16, that is, UTF-16 with a byte order mark. This is the most useful for general input and output in UTF-16. Streams can be made which read or write wth this encoding." }
{ $see-also "encodings-introduction" } ;

HELP: utf16n
{ $class-description "The encoding descriptor for UTF-16 without a byte order mark in native endian order. This is useful mostly for FFI calls which take input of strings of the type " { $snippet "wchar_t*" } "." }
{ $see-also "encodings-introduction" } ;

HELP: choose-utf16-endian
{ $values { "descriptor" "either " { $link utf16le } " or " { $link utf16be } } }
{ $description "Outputs the UTF-16 encoding descriptor matching the native byte order of the current CPU (" { $link utf16le } " on little-endian platforms and " { $link utf16be } " on big-endian platforms)." } ;

HELP: missing-bom
{ $error-description "Thrown when creating a decoder with the " { $link utf16 } " encoding descriptor and the stream does not begin with a valid UTF-16 byte order mark (" { $snippet "0xFF 0xFE" } " or " { $snippet "0xFE 0xFF" } ")." } ;

{ utf16 utf16le utf16be utf16n } related-words
