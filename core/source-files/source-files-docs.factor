USING: compiler.units help.markup help.syntax io.pathnames
kernel quotations source-files.errors strings vocabs.loader ;
IN: source-files

ARTICLE: "source-files" "Source files"
"Words in the " { $vocab-link "source-files" } " vocabulary are used to keep track of loaded source files. This is used to implement " { $link "vocabs.refresh" } "."
$nl
"The source file database:"
{ $subsections
    source-files
    current-source-file
    path>source-file
}
"The class of source files:"
{ $subsections
    source-file
    <source-file>
}
"Words intended for the parser:"
{ $subsections
    with-source-file
    record-checksum
    record-definitions
    record-top-level-form
    rollback-source-file
    wrap-source-file-error
}
"Removing a source file from the database:"
{ $subsections forget-source }
"Updating the database:"
{ $subsections reset-checksums }
"The " { $link pathname } " class implements the definition protocol by working with the corresponding source file; see " { $link "definitions" } "." ;

ABOUT: "source-files"

HELP: source-files
{ $var-description "An assoc mapping pathname strings to " { $link source-file } " instances, representing loaded source files." } ;

HELP: path>source-file
{ $values { "path" "a pathname string" } { "source-file" source-file } }
{ $description "Outputs the source file associated to a path name, creating the source file first if it doesn't exist. Source files are retained in the " { $link source-files } " variable." } ;

HELP: source-file
{ $class-description "Instances retain information about loaded source files, and have the following slots:"
    { $slots
        { "path" { "a pathname string." } }
        { "top-level-form" { " - a " { $link quotation } " composed of any code not used to define new words and classes" } }
        { "checksum" { "the CRC32 checksum of the source file's contents at the time it was most recently loaded." } }
        { "definitions" { "a pair of assocs, containing definitions and classes defined in this source file, respectively" } }
        { "main" { "a word that gets called if you " { $link run } " the vocabulary" } }
    }
} ;

HELP: record-checksum
{ $values { "lines" "a sequence of strings" } { "source-file" source-file } }
{ $description "Records the CRC32 checksum of the source file's contents." }
$low-level-note ;

HELP: reset-checksums
{ $description "Resets recorded modification times and CRC32 checksums for all loaded source files, creating a checkpoint for " { $link "vocabs.refresh" } "." } ;

HELP: forget-source
{ $values { "path" "a pathname string" } }
{ $description "Forgets all information known about a source file." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." } ;

HELP: record-definitions
{ $values { "source-file" source-file } }
{ $description "Records that all " { $link new-definitions } " were defined in " { $snippet "file" } "." } ;

HELP: rollback-source-file
{ $values { "source-file" source-file } }
{ $description "Records information to the source file after an incomplete parse which ended with an error." } ;

HELP: current-source-file
{ $var-description "Stores the " { $link source-file } " being parsed. The " { $snippet "path" } " of this object comes from the input parameter to " { $link with-source-file } "." } ;

HELP: <source-file>
{ $values { "path" string } { "source-file" source-file } }
{ $description "Creates a new " { $link source-file } " instance for " { $snippet "path" } " with empty definitions." } ;

HELP: record-top-level-form
{ $values { "quot" quotation } { "source-file" source-file } }
{ $description "Stores " { $snippet "quot" } " in the " { $snippet "top-level-form" } " slot of " { $snippet "source-file" } " and notifies definition observers when not bootstrapping." }
$low-level-note ;

HELP: wrap-source-file-error
{ $values { "error" "an error" } }
{ $description "Rolls back " { $link current-source-file } ", wraps " { $snippet "error" } " in a " { $link source-file-error } " tagged with the current source file's path, and rethrows it." } ;

HELP: with-source-file
{ $values { "name" string } { "quot" quotation } }
{ $description "Calls " { $snippet "quot" } " with " { $link current-source-file } " bound to the " { $link source-file } " for " { $snippet "name" } " and " { $link old-definitions } " bound to its previous definitions, wrapping any thrown error with " { $link wrap-source-file-error } "." }
{ $notes "This word should be called from inside " { $link with-compilation-unit } "." } ;
