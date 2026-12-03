USING: help.markup help.syntax strings ;
IN: strings.parser

ARTICLE: "strings.parser" "String literal parser"
"The " { $vocab-link "strings.parser" } " vocabulary implements parsing and unescaping of Factor string literals."
{ $subsections
    parse-string
    unescape-string
    escape
    name>char-hook
    bad-escape
} ;

ABOUT: "strings.parser"

HELP: bad-escape
{ $error-description "Indicates the parser encountered an invalid escape code following a backslash (" { $snippet "\\" } ") in a string literal. See " { $link "escape" } " for a list of valid escape codes." } ;

HELP: escape
{ $values { "escape" "a single-character escape" } { "ch" "a character" } }
{ $description "Converts from a single-character escape code and the corresponding character." }
{ $examples { $example "USING: kernel prettyprint strings.parser ;" "CHAR: n escape CHAR: \\n = ." "t" } } ;

HELP: name>char-hook
{ $var-description "Stores a quotation with stack effect " { $snippet "( name -- char )" } " used to resolve named Unicode character escapes such as " { $snippet "\\u{...}" } " in string literals." } ;

HELP: unescape-string
{ $values { "str" string } { "str'" string } }
{ $description "Expands backslash escape sequences in " { $snippet "str" } " and outputs the resulting string." }
{ $errors "Throws a " { $link bad-escape } " error if " { $snippet "str" } " contains an invalid escape sequence." } ;

HELP: parse-string
{ $values { "str" "a new " { $link string } } }
{ $description "Parses one or more lines until a quote (\"), interpreting escape codes along the way." }
{ $errors "Throws an error if the string contains an invalid escape sequence." }
$parsing-note ;
