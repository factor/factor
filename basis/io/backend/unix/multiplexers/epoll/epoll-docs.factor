USING: help.markup help.syntax ;
IN: io.backend.unix.multiplexers.epoll

ARTICLE: "io.backend.unix.multiplexers.epoll" "Linux epoll I/O multiplexer"
"The " { $vocab-link "io.backend.unix.multiplexers.epoll" } " vocabulary implements the Unix I/O multiplexer protocol for Linux using epoll. It manages epoll file descriptors, event arrays, and callback registration." ;

ABOUT: "io.backend.unix.multiplexers.epoll"
