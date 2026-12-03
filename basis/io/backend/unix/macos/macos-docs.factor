USING: help.markup help.syntax ;
IN: io.backend.unix.macos

ARTICLE: "io.backend.unix.macos" "Non-blocking I/O backend for macOS"
"The " { $vocab-link "io.backend.unix.macos" } " vocabulary configures the macOS non-blocking I/O backend using CFRunLoop or kqueue multiplexers and starts the signal pipe thread." ;

ABOUT: "io.backend.unix.macos"
