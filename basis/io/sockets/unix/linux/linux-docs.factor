USING: help.markup help.syntax ;
IN: io.sockets.unix.linux

ARTICLE: "io.sockets.unix.linux" "Linux Unix socket behavior"
"The " { $vocab-link "io.sockets.unix.linux" } " vocabulary provides Linux-specific overrides for Unix socket operations. It resolves localhost binding to the IPv4 wildcard address to account for shared IPv4 and IPv6 port spaces." ;

ABOUT: "io.sockets.unix.linux"
