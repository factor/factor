USING: help.markup help.syntax io io.backend kernel quotations
sequences ;
IN: io.files

ARTICLE: "io.files.examples" "Examples of reading and writing files"
"Sort the lines in a file and write them back to the same file:"
{ $code
    "USING: io io.encodings.utf8 io.files sequences sorting ;"
    "\"lines.txt\" utf8 [ file-lines natural-sort ] 2keep set-file-lines"
}
"Read 1024 bytes from a file:"
{ $code
    "USING: io io.encodings.binary io.files ;"
    "\"data.bin\" binary [ 1024 read ] with-file-reader"
} ;

ARTICLE: "io.files.backend" "File I/O backend protocol"
"Low-level mixins and hooks implemented by platform-specific " { $link io-backend } " backends:"
{ $subsections
    file-reader
    file-writer
    (file-reader)
    (file-writer)
    (file-writer-secure)
    (file-appender)
    init-resource-path
}
"Non-blocking I/O port polling protocol and event symbols:"
{ $subsections
    +input+
    +output+
    +retry+
    refill
    drain
    wait-for-fd
} ;

ARTICLE: "io.files" "Reading and writing files"
{ $subsections "io.files.examples" }
"File streams:"
{ $subsections
    <file-reader>
    <file-writer>
    <file-writer-secure>
    <file-appender>
}
"Reading and writing the entire contents of a file; this is only recommended for smaller files:"
{ $subsections
    file-contents
    set-file-contents
    change-file-contents
    file-lines
    set-file-lines
    change-file-lines
}
"Utility combinators:"
{ $subsections
    with-file-reader
    with-file-writer
    with-file-writer-secure
    with-file-appender
}
"Checking whether files exist:"
{ $subsections
    check-file-exists
    if-file-exists
    when-file-exists
    unless-file-exists
    no-such-file
}
"Low-level file I/O backend protocol:"
{ $subsections "io.files.backend" } ;

ABOUT: "io.files"

HELP: <file-reader>
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "stream" "an input stream" } }
{ $description "Outputs an input stream for reading from the specified pathname using the given encoding." }
{ $notes "Most code should use " { $link with-file-reader } " instead, to ensure the stream is properly disposed of after." }
{ $errors "Throws an error if the file is unreadable." } ;

HELP: <file-writer>
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "stream" "an output stream" } }
{ $description "Outputs an output stream for writing to the specified pathname using the given encoding. The file's length is truncated to zero." }
{ $notes "Most code should use " { $link with-file-writer } " instead, to ensure the stream is properly disposed of after." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: <file-writer-secure>
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "stream" "an output stream" } }
{ $description "Outputs an output stream for exclusively creating and writing to a new file at " { $snippet "path" } " with restricted owner-only permissions using the given encoding." }
{ $notes "Most code should use " { $link with-file-writer-secure } " instead, to ensure the stream is properly disposed of after." }
{ $errors "Throws an error if the file already exists or cannot be created." } ;

HELP: <file-appender>
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "stream" "an output stream" } }
{ $description "Outputs an output stream for writing to the specified pathname using the given encoding. The stream begins writing at the end of the file." }
{ $notes "Most code should use " { $link with-file-appender } " instead, to ensure the stream is properly disposed of after." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: with-file-reader
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "quot" quotation } }
{ $description "Opens a file for reading and calls the quotation using " { $link with-input-stream } "." }
{ $errors "Throws an error if the file is unreadable." } ;

HELP: with-file-writer
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "quot" quotation } }
{ $description "Opens a file for writing using the given encoding and calls the quotation using " { $link with-output-stream } "." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: with-file-writer-secure
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "quot" quotation } }
{ $description "Exclusively creates a new file with restricted owner-only permissions using " { $link <file-writer-secure> } " and calls the quotation using " { $link with-output-stream } "." }
{ $errors "Throws an error if the file already exists or cannot be created." } ;

HELP: with-file-appender
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "quot" quotation } }
{ $description "Opens a file for appending using the given encoding and calls the quotation using " { $link with-output-stream } "." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: set-file-lines
{ $values { "seq" "an array of strings" } { "path" "a pathname string" } { "encoding" "an encoding descriptor" } }
{ $description "Sets the contents of a file to the strings with the given encoding." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: file-lines
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "seq" "an array of strings" } }
{ $description "Opens the file at the given path using the given encoding, and returns a list of the lines in that file." }
{ $examples
  { $example
    "USING: io.files io.encodings.utf8 prettyprint sequences ;"
    "\"resource:core/kernel/kernel.factor\" utf8 file-lines first ."
    "\"! Copyright (C) 2004, 2009 Slava Pestov.\""
  }
}
{ $errors "Throws an error if the file cannot be opened for reading." } ;

HELP: change-file-lines
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "quot" quotation } }
{ $description "Reads the file lines, transforms the file lines, and writes them back to the same file name. Preserves the original line separators by position and whether the final line has a separator. Additional line separators use the first separator found in the file, or LF if there are none. An empty transformation preserves the text, including mixed line endings." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: set-file-contents
{ $values { "seq" sequence } { "path" "a pathname string" } { "encoding" "an encoding descriptor" } }
{ $description "Sets the contents of a file to a sequence with the given encoding." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: change-file-contents
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "quot" quotation } }
{ $description "Reads the file, transforms the file contents, and writes it back to the same file name." }
{ $errors "Throws an error if the file cannot be opened for writing." } ;

HELP: file-contents
{ $values { "path" "a pathname string" } { "encoding" "an encoding descriptor" } { "seq" sequence } }
{ $description "Opens the file at the given path using the given encoding, and the contents of that file as a sequence." }
{ $errors "Throws an error if the file cannot be opened for reading." } ;

{ set-file-lines file-lines change-file-lines set-file-contents file-contents change-file-contents } related-words

HELP: file-exists?
{ $values { "path" "a pathname string" } { "?" boolean } }
{ $description "Tests if the file named by " { $snippet "path" } " exists." } ;

HELP: check-file-exists
{ $values { "path" "a pathname string" } }
{ $description "Check if a file exists, otherwise throw a " { $link no-such-file } " error." }
{ $errors "Throws an error if the file does not exist." } ;

HELP: if-file-exists
{ $values { "path" "a pathname string" } { "true" { $quotation ( ..a path -- ..b ) } } { "false" { $quotation ( ..a path -- ..b ) } } }
{ $description "If " { $snippet "path" } " is a file that exists, calls the " { $snippet "true" } " quotation, otherwise calls the " { $snippet "false" } " quotation." }
{ $notes "It is possible for the file to be created or deleted after the call to " { $link file-exists? } " but before running " { $snippet "true" } " or " { $snippet "false" } ". If that is a concern, you might want to open the file for reading or writing, as needed." } ;

HELP: when-file-exists
{ $values { "path" "a pathname string" } { "quot" { $quotation ( ... path -- ... ) } } }
{ $description "If " { $snippet "path" } " is a file that exists, calls the " { $snippet "quot" } " quotation." }
{ $notes "It is possible for the file to be created or deleted after the call to " { $link file-exists? } " but before running " { $snippet "quot" } ". If that is a concern, you might want to open the file for reading or writing, as needed." } ;

HELP: unless-file-exists
{ $values { "path" "a pathname string" } { "quot" { $quotation ( ... path -- ... ) } } }
{ $description "If " { $snippet "path" } " is a file that does not exist, calls the " { $snippet "quot" } " quotation." }
{ $notes "It is possible for the file to be created or deleted after the call to " { $link file-exists? } " but before running " { $snippet "quot" } ". If that is a concern, you might want to open the file for reading or writing, as needed." } ;

{ if-file-exists when-file-exists unless-file-exists } related-words

HELP: no-such-file
{ $error-description "Thrown by " { $link check-file-exists } " when the specified file path does not exist." } ;

HELP: file-reader
{ $class-description "Mixin class of binary file input streams returned by " { $link (file-reader) } ". Instances have stream element type " { $link +byte+ } "." } ;

HELP: file-writer
{ $class-description "Mixin class of binary file output streams returned by " { $link (file-writer) } ", " { $link (file-writer-secure) } ", and " { $link (file-appender) } ". Instances have stream element type " { $link +byte+ } "." } ;

HELP: (file-reader)
{ $values { "path" "a normalized pathname string" } { "stream" file-reader } }
{ $contract "I/O backend hook that opens an existing file at " { $snippet "path" } " and returns a binary " { $link file-reader } " stream." }
$low-level-note ;

HELP: (file-writer)
{ $values { "path" "a normalized pathname string" } { "stream" file-writer } }
{ $contract "I/O backend hook that creates or truncates the file at " { $snippet "path" } " and returns a binary " { $link file-writer } " stream." }
$low-level-note ;

HELP: (file-writer-secure)
{ $values { "path" "a normalized pathname string" } { "stream" file-writer } }
{ $contract "I/O backend hook that exclusively creates a new file at " { $snippet "path" } " with restricted owner-only permissions and returns a binary " { $link file-writer } " stream." }
$low-level-note ;

HELP: (file-appender)
{ $values { "path" "a normalized pathname string" } { "stream" file-writer } }
{ $contract "I/O backend hook that opens or creates the file at " { $snippet "path" } " for appending and returns a binary " { $link file-writer } " stream." }
$low-level-note ;

HELP: +retry+
{ $description "I/O event symbol returned by " { $link refill } " or " { $link drain } " indicating that the non-blocking operation should be retried immediately without suspending." } ;

HELP: +input+
{ $description "I/O event symbol indicating that a handle should wait until input data is ready to be read." } ;

HELP: +output+
{ $description "I/O event symbol indicating that a handle should wait until output data can be written." } ;

HELP: refill
{ $values { "port" "an input port" } { "handle" "an OS I/O handle" } { "event/f" { $or +input+ +output+ +retry+ f } } }
{ $contract "Attempts a non-blocking read from " { $snippet "handle" } " into " { $snippet "port" } "'s buffer. Outputs " { $link f } " on completion, or an event symbol (" { $link +input+ } ", " { $link +output+ } ", or " { $link +retry+ } ") to wait for." }
$low-level-note ;

HELP: drain
{ $values { "port" "an output port" } { "handle" "an OS I/O handle" } { "event/f" { $or +input+ +output+ +retry+ f } } }
{ $contract "Attempts a non-blocking write from " { $snippet "port" } "'s buffer to " { $snippet "handle" } ". Outputs " { $link f } " when the buffer has been drained, or an event symbol (" { $link +input+ } ", " { $link +output+ } ", or " { $link +retry+ } ") to wait for." }
$low-level-note ;

HELP: wait-for-fd
{ $values { "handle" "an OS I/O handle" } { "event" { $or +input+ +output+ +retry+ } } }
{ $contract "I/O backend hook that suspends the current thread until " { $snippet "handle" } " is ready for the specified I/O " { $snippet "event" } "." }
$low-level-note ;

HELP: init-resource-path
{ $description "Initializes the global " { $snippet "\"resource-path\"" } " variable from the " { $snippet "-resource-path=" } " command-line argument if provided, defaulting to the parent directory of the current image." } ;
