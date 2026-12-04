USING: help.markup help.syntax math strings ;
IN: math.text.french

HELP: number>text
{ $values { "n" integer } { "str" string } }
{ $description "Return the a string describing " { $snippet "n" } " in French. Numbers with absolute value equal to or greater than 10^12 will be returned using their numeric representation." } ;

ARTICLE: "math.text.french" "French integer text conversion"
"The " { $vocab-link "math.text.french" } " vocabulary converts integers into written French text using French number literals and long-scale unit suffixes." ;

ABOUT: "math.text.french"
