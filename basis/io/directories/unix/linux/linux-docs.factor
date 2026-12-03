USING: help.markup help.syntax ;
IN: io.directories.unix.linux

ARTICLE: "io.directories.unix.linux" "Linux directory listing support"
"The " { $vocab-link "io.directories.unix.linux" } " vocabulary implements Linux-specific directory entry enumeration for Unix directory operations. It reads directory streams via readdir64 and converts entries into Factor directory entry objects." ;

ABOUT: "io.directories.unix.linux"
