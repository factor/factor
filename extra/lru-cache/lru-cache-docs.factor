USING: help.markup help.syntax ;
IN: lru-cache

ARTICLE: "lru-cache" "Least Recently Used cache implementation"
"The " { $vocab-link "lru-cache" } " vocabulary implements a Least Recently Used cache associative collection backed by a linked-assoc and doubly linked list. It provides constructors and assoc methods that promote accessed entries and evict the oldest entry when full." ;

ABOUT: "lru-cache"
