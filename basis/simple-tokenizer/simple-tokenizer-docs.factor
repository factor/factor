USING: help.markup help.syntax strings ;
IN: simple-tokenizer

HELP: tokenize
{ $values { "input" string } { "ast" "a sequence of strings" } }
{ $description
    "Tokenize a string. Supported syntax:"
    { $list
        { { $snippet "foo bar baz" } " - simple tokens" }
        { { $snippet "foo\\ bar" } " - token with an escaped space" }
        { { $snippet "\"foo bar\"" } " - quoted token" }
    }
} ;

ARTICLE: "simple-tokenizer" "Simple shell-style string tokenizer"
"The " { $vocab-link "simple-tokenizer" } " vocabulary defines an EBNF-based tokenizer for splitting strings into whitespace-separated arguments with quote and escape handling."
{ $subsections
    tokenize
} ;

ABOUT: "simple-tokenizer"
