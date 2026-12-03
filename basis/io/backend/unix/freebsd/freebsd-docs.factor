USING: help.markup help.syntax ;
IN: io.backend.unix.freebsd

ARTICLE: "io.backend.unix.freebsd" "FreeBSD kqueue I/O backend"
"The " { $vocab-link "io.backend.unix.freebsd" } " vocabulary implements the FreeBSD I/O backend using the kqueue multiplexer. It sets the active I/O backend, initializes the global multiplexer, and registers the signal pipe startup hook." ;

ABOUT: "io.backend.unix.freebsd"
