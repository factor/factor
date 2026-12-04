USING: help.markup help.syntax ;
IN: redis.command-writer

ARTICLE: "redis.command-writer" "Redis RESP command serialization"
"The " { $vocab-link "redis.command-writer" } " vocabulary serializes Redis command tokens and arguments into RESP arrays of bulk strings on the binary output stream." ;

ABOUT: "redis.command-writer"
