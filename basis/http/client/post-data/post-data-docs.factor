IN: http.client.post-data
USING: http http.client.post-data help.markup help.syntax kernel ;

HELP: >post-data
{ $values { "object" object } { "post-data" { $maybe post-data } } }
{ $description "Converts an object into a " { $link post-data } " tuple instance." } ;

ARTICLE: "http.client.post-data-vocab" "HTTP client POST data serialization"
"The " { $vocab-link "http.client.post-data" } " vocabulary serializes HTTP POST request payloads and sets content-length, transfer-encoding, and content-type headers."
{ $subsections
    >post-data
} ;

ABOUT: "http.client.post-data-vocab"
