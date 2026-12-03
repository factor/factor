USING: help.markup help.syntax strings xml.data ;
IN: html

HELP: simple-page
{ $values { "title" string } { "head" "XML data" } { "body" "XML data" }
{ "xml" xml } }
{ $description "Constructs a simple XHTML page with a " { $snippet "head" } " and " { $snippet "body" } " tag. The given XML data is spliced into the two child tags, and a title is also added to the head tag." } ;

ARTICLE: "html" "HTML generation and formatting utilities"
"The " { $vocab-link "html" } " vocabulary provides helper words for building XHTML pages, links, images, and error spans using XML syntax."
{ $subsections
    simple-page
} ;

ABOUT: "html"
