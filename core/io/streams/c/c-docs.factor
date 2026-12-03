USING: alien byte-vectors classes destructors help.markup
help.syntax io io.backend io.files math sequences strings ;
IN: io.streams.c

ARTICLE: "io.streams.c" "ANSI C streams"
"C streams are found in the " { $vocab-link "io.streams.c" } " vocabulary; they are " { $link "stream-protocol" } " implementations which read and write C " { $snippet "FILE*" } " handles."
{ $subsections
    c-stream
    c-reader
    c-writer
    new-c-stream
    <c-reader>
    <c-writer>
}
"Underlying primitives and helpers used to implement the above:"
{ $subsections
    fopen
    (fopen)
    fwrite
    fflush
    fclose
    fputc
    fgetc
    fread-unsafe
    fseek
    ftell
    read-until-loop
}
"The three standard file handles and stdio utilities:"
{ $subsections
    stdin-handle
    stdout-handle
    stderr-handle
    init-c-stdio
    show
} ;

ABOUT: "io.streams.c"

HELP: c-stream
{ $class-description "Base class for streams backed by a C " { $snippet "FILE*" } " handle. Inherits from " { $link disposable } " and closes the underlying handle with " { $link fclose } " when disposed." }
{ $slots
    { "handle" "the underlying C FILE* handle" }
} ;

HELP: c-reader
{ $class-description "A subclass of " { $link c-stream } " implementing " { $link input-stream } " and " { $link file-reader } " using C standard library input functions." } ;

HELP: c-writer
{ $class-description "A subclass of " { $link c-stream } " implementing " { $link output-stream } " and " { $link file-writer } " using C standard library output functions." } ;

HELP: new-c-stream
{ $values { "handle" "a C FILE* handle" } { "class" class } { "c-stream" c-stream } }
{ $description "Constructs a new disposable " { $link c-stream } " subclass instance wrapping the given C " { $snippet "FILE*" } " handle." } ;

HELP: <c-reader>
{ $values { "handle" "a C FILE* handle" } { "stream" "a new stream" } }
{ $description "Creates a stream which reads data by calling C standard library functions." }
{ $notes "Usually C streams are only used during bootstrap, and non-blocking OS-specific I/O routines are used during normal operation." } ;

HELP: <c-writer>
{ $values { "handle" "a C FILE* handle" } { "stream" "a new stream" } }
{ $description "Creates a stream which writes data by calling C standard library functions." }
{ $notes "Usually C streams are only used during bootstrap, and non-blocking OS-specific I/O routines are used during normal operation." } ;

HELP: (fopen)
{ $values { "path" c-ptr } { "mode" c-ptr } { "alien" "a C FILE* handle" } }
{ $description "Low-level primitive calling C " { $snippet "fopen(3)" } " with null-terminated C strings for " { $snippet "path" } " and " { $snippet "mode" } "." }
{ $errors "Throws an error if the file could not be opened." }
{ $notes "Most code should use " { $link fopen } " or high-level file stream words in " { $vocab-link "io.files" } " instead." } ;

HELP: fopen
{ $values { "path" "a pathname string" } { "mode" "an access mode specifier" } { "alien" "a C FILE* handle" } }
{ $description "Opens a file named by " { $snippet "path" } ". The " { $snippet "mode" } " parameter should be something like " { $snippet "\"r\"" } " or " { $snippet "\"rw\"" } "; consult the " { $snippet "fopen(3)" } " manual page for details." }
{ $errors "Throws an error if the file could not be opened." }
{ $notes "User code should call " { $link <file-reader> } " or " { $link <file-writer> } " to get a high level stream." } ;

HELP: fwrite
{ $values { "data" c-ptr } { "length" integer } { "alien" "a C FILE* handle" } }
{ $description "Writes some bytes to a C FILE* handle." }
{ $errors "Throws an error if the output operation failed." } ;

HELP: fflush
{ $values { "alien" "a C FILE* handle" } }
{ $description "Forces pending output on a C FILE* handle to complete." }
{ $errors "Throws an error if the output operation failed." } ;

HELP: fclose
{ $values { "alien" "a C FILE* handle" } }
{ $description "Closes a C FILE* handle." } ;

HELP: fgetc
{ $values { "alien" "a C FILE* handle" } { "byte/f" { $maybe "an integer from 0 to 255" } } }
{ $description "Reads a single byte from a C FILE* handle, and outputs " { $link f } " on end of file." }
{ $errors "Throws an error if the input operation failed." } ;

HELP: fputc
{ $values { "byte" "an integer from 0 to 255" } { "alien" "a C FILE* handle" } }
{ $description "Writes a single byte to a C FILE* handle." }
{ $errors "Throws an error if the output operation failed." } ;

HELP: fread-unsafe
{ $values { "n" "a positive integer" } { "buf" c-ptr } { "alien" "a C FILE* handle" } { "count" integer } }
{ $description "Reads " { $snippet "n" } " bytes from a C FILE* handle into the memory referenced by " { $snippet "buf" } ", and outputs the number of characters read. Zero is output on end of file." }
{ $warning "This word does not check whether " { $snippet "buf" } " is large enough to accommodate the requested number of bytes. Memory corruption will occur if this is not the case." }
{ $errors "Throws an error if the input operation failed." } ;

HELP: fseek
{ $values { "offset" integer } { "whence" integer } { "alien" "a C FILE* handle" } }
{ $description "Sets the file position indicator of a C FILE* handle to " { $snippet "offset" } " bytes relative to " { $snippet "whence" } " (corresponding to C " { $snippet "SEEK_SET" } ", " { $snippet "SEEK_CUR" } ", or " { $snippet "SEEK_END" } ")." }
{ $errors "Throws an error if the seek operation failed." } ;

HELP: ftell
{ $values { "alien" "a C FILE* handle" } { "n" integer } }
{ $description "Outputs the current file position indicator of a C FILE* handle." }
{ $errors "Throws an error if the operation failed." } ;

HELP: read-until-loop
{ $values { "handle" "a C FILE* handle" } { "seps" sequence } { "accum" byte-vector } { "ch" { $maybe "a byte" } } }
{ $description "Reads bytes from " { $snippet "handle" } " into " { $snippet "accum" } " until a byte in " { $snippet "seps" } " or end of file is reached, returning " { $snippet "accum" } " and the terminating byte (or " { $link f } " on end of file)." } ;

HELP: stdin-handle
{ $values { "alien" "a C FILE* handle" } }
{ $description "Outputs the console standard input file handle." } ;

HELP: stdout-handle
{ $values { "alien" "a C FILE* handle" } }
{ $description "Outputs the console standard output file handle." } ;

HELP: stderr-handle
{ $values { "alien" "a C FILE* handle" } }
{ $description "Outputs the console standard error file handle." } ;

HELP: init-c-stdio
{ $description "Initializes the standard I/O streams via " { $link set-stdio } " using " { $link stdin-handle } ", " { $link stdout-handle } ", and " { $link stderr-handle } " wrapped in " { $link c-reader } " and " { $link c-writer } " streams." } ;

HELP: show
{ $values { "msg" string } }
{ $description "Writes " { $snippet "msg" } " followed by a newline directly to " { $link stdout-handle } " using low-level C I/O primitives and flushes it. Useful for debugging in contexts where the high-level I/O system is unavailable." } ;
