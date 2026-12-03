USING: help.markup help.syntax io ;
IN: io.backend

HELP: io-backend
{ $var-description "Global variable holding the current I/O backend singleton, used to dispatch platform-specific I/O hooks such as " { $link init-io } ", " { $link init-stdio } ", and " { $link io-multiplex } ". Defaults to " { $link c-io-backend } " during bootstrap." } ;

HELP: c-io-backend
{ $class-description "The default ANSI C I/O backend singleton used during bootstrap and on platforms without a native non-blocking I/O backend." } ;

HELP: set-io-backend
{ $values { "io-backend" "an I/O backend singleton" } }
{ $description "Sets the global " { $link io-backend } " variable and initializes the new backend by calling " { $link init-io } ", " { $link init-stdio } ", and the " { $vocab-link "io.files" } " startup hook." } ;

HELP: io-multiplex
{ $values { "nanos" "a non-negative integer" } }
{ $contract "Waits up to " { $snippet "nanos" } " nanoseconds for pending I/O requests to complete." } ;

HELP: init-io
{ $contract "Initializes the I/O system. Called on startup." } ;

HELP: init-stdio
{ $contract "Initializes the global " { $link input-stream } ", " { $link output-stream } ", and " { $link error-stream } ". Called on startup." } ;

HELP: set-stdio
{ $values { "input" "an input stream" } { "output" "an output stream" } { "error" "an output stream" } }
{ $description "Wraps the given binary streams in UTF-8 encoders and decoders and stores them in the global " { $link input-stream } ", " { $link output-stream } ", and " { $link error-stream } " variables." } ;

ARTICLE: "io.backend" "I/O backend"
"The " { $vocab-link "io.backend" } " vocabulary defines the hook protocol implemented by platform-specific I/O backends."
{ $subsections
    io-backend
    c-io-backend
    set-io-backend
}
"Backend initialization and multiplexing hooks:"
{ $subsections
    init-io
    init-stdio
    set-stdio
    io-multiplex
}
{ $see-also normalize-path } ;

ABOUT: "io.backend"
