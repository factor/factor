USING: alien arrays byte-arrays help.markup help.syntax
io.encodings.utf16 io.encodings.utf8 kernel math sequences
strings ;
IN: alien.strings

HELP: string>alien
{ $values { "string" string } { "encoding" "an encoding descriptor" } { "byte-array" byte-array } }
{ $description "Encodes a string together with a trailing null code point using the given encoding, and stores the resulting bytes in a freshly-allocated byte array." }
{ $errors "Throws an " { $link invalid-c-string } " error if the string contains null characters, or an encoding error if it contains characters not representable in the given encoding." } ;

HELP: alien>string
{ $values { "c-ptr" c-ptr } { "encoding" "an encoding descriptor" } { "string/f" "a string or " { $link f } } }
{ $description "Reads a null-terminated C string from the specified address with the given encoding." } ;

HELP: invalid-c-string
{ $error-description "Thrown by " { $link check-c-string } " or " { $link string>alien } " when converting a Factor string that contains a null code point to a null-terminated C string." } ;

HELP: check-c-string
{ $values { "string" string } }
{ $description "Checks that " { $snippet "string" } " does not contain any null code points." }
{ $errors "Throws an " { $link invalid-c-string } " error if " { $snippet "string" } " contains a null code point." } ;

HELP: native-string-encoding
{ $values { "encoding" "an encoding descriptor" } }
{ $description "Outputs the native C string encoding used by the current operating system: " { $link utf8 } " on Unix and " { $link utf16n } " on Windows." } ;

HELP: alien>native-string
{ $values { "alien" c-ptr } { "string" { $maybe string } } }
{ $description "Reads a null-terminated C string from " { $snippet "alien" } " using " { $link native-string-encoding } "." } ;

HELP: native-string>alien
{ $values { "string" string } { "alien" byte-array } }
{ $description "Encodes " { $snippet "string" } " as a null-terminated C string in a freshly-allocated " { $link byte-array } " using " { $link native-string-encoding } "." }
{ $errors "Throws an " { $link invalid-c-string } " error if " { $snippet "string" } " contains null characters." } ;

HELP: dll-path
{ $values { "dll" dll } { "string" string } }
{ $description "Outputs the filesystem path of a " { $link dll } " handle as a Factor string, decoded using " { $link native-string-encoding } "." } ;

HELP: string>symbol
{ $values { "str/seq" { $or string sequence } } { "alien" alien } }
{ $description "Converts the string to a format which is a valid symbol name for the Factor VM's compiled code linker. By performing this conversion ahead of time, the image loader can run without allocating memory."
$nl
"On all platforms, symbols are ASCII strings." } ;

HELP: symbol>string
{ $values { "symbol(s)" { $or byte-array array } } { "string" string } }
{ $description "Decodes a UTF-8 encoded C symbol " { $link byte-array } ", or an " { $link array } " of symbol byte arrays (joined with " { $snippet "\", \"" } "), into a Factor string." } ;

HELP: special-object>string
{ $values { "n" integer } { "str" string } }
{ $description "Reads the VM special object at index " { $snippet "n" } " and decodes it from a null-terminated UTF-8 C string into a Factor string." } ;

ARTICLE: "alien.strings" "Alien string utilities"
"The " { $vocab-link "alien.strings" } " vocabulary provides words for converting between Factor strings and null-terminated C strings. See " { $link "c-strings" } " for " { $link string>alien } ", " { $link alien>string } ", and automatic C string conversions."
$nl
"Native OS string encoding and conversions:"
{ $subsections
    native-string-encoding
    alien>native-string
    native-string>alien
    dll-path
}
"Validating C strings:"
{ $subsections
    check-c-string
    invalid-c-string
}
"VM linker symbols and special-object strings:"
{ $subsections
    string>symbol
    symbol>string
    special-object>string
}
{ $see-also "c-strings" } ;

ABOUT: "alien.strings"
