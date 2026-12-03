USING: help.markup help.syntax ;
IN: io.mmap.windows

ARTICLE: "io.mmap.windows" "Windows memory-mapped file support"
"The " { $vocab-link "io.mmap.windows" } " vocabulary implements memory-mapped file access on Windows using CreateFileMapping and MapViewOfFile. It manages paired Win32 file and mapping handles with deterministic disposal." ;

ABOUT: "io.mmap.windows"
