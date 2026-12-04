! Copyright (C) 2010 John Benediktsson
! See https://factorcode.org/license.txt for BSD license

USING: help.markup help.syntax io.files.trash ;

IN: io.files.trash

HELP: send-to-trash
{ $values { "path" "a file path" } }
{ $description
    "Send a file path to the trash bin."
} ;

ARTICLE: "io.files.trash" "Cross-platform trash bin support"
"The " { $vocab-link "io.files.trash" } " vocabulary provides a cross-platform interface for sending files to the system trash bin, dispatching to Windows, macOS, or Unix implementations based on the host operating system." ;

ABOUT: "io.files.trash"
