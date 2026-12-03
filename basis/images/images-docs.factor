USING: help.markup help.syntax math ;
IN: images

HELP: rowstride
{ $values { "image" image } { "n" integer } }
{ $description "Returns an images rowstride metric." } ;

ARTICLE: "images-vocab" "Bitmap image pixel format definitions"
"The " { $vocab-link "images" } " vocabulary defines pixel component orders, component types, and layout utilities for bitmap images."
{ $subsections
    rowstride
} ;

ABOUT: "images-vocab"
