USING: help.markup help.syntax ;
IN: io.files.windows

HELP: open-read
{ $values { "path" "a filesystem path" } { "win32-file" "a win32 file-handle" } }
{ $description "Opens a file for reading and returns a filehandle to it." }
{ $examples
  { $unchecked-example
    "USING: io.files.windows prettyprint ;"
    "\"resource:core/kernel/kernel.factor\" absolute-path open-read ."
    "T{ win32-file { handle ALIEN: 234 } { ptr 0 } }"
  }
} ;

ARTICLE: "io.files.windows" "Windows file I/O implementation"
"The " { $vocab-link "io.files.windows" } " vocabulary implements Windows file I/O using Win32 APIs and handle wrappers. It defines the win32-file tuple, file creation flags, sharing modes, and resource disposal behavior." ;

ABOUT: "io.files.windows"
