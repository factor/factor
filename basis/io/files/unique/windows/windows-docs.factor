USING: help.markup help.syntax ;
IN: io.files.unique.windows

ARTICLE: "io.files.unique.windows" "Windows unique temporary files"
"The " { $vocab-link "io.files.unique.windows" } " vocabulary implements atomic unique temporary file creation on Windows. It opens new files with CREATE_NEW disposition and immediately disposes of the handle." ;

ABOUT: "io.files.unique.windows"
