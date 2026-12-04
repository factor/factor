USING: help.syntax help.markup ;
IN: yahoo

HELP: yahoo-search
{ $values { "search" search } { "seq" "sequence of arrays of length 3" } }
{ $description "Uses Yahoo's REST API to search for the specified query, getting the number of answers specified. Returns a sequence of " { $link result } " instances." } ;

ARTICLE: "yahoo" "Yahoo! XML web search client"
"The " { $vocab-link "yahoo" } " vocabulary provides an example client for querying the Yahoo! Web Search API and parsing XML search results into tuples." ;

ABOUT: "yahoo"
