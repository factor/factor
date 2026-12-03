USING: help.markup help.syntax ;
IN: io.backend.unix.linux

ARTICLE: "io.backend.unix.linux" "Linux epoll I/O backend"
"The " { $vocab-link "io.backend.unix.linux" } " vocabulary implements the Linux I/O backend using the epoll multiplexer. It sets the active I/O backend, initializes the global multiplexer, and registers the signal pipe startup hook." ;

ABOUT: "io.backend.unix.linux"
