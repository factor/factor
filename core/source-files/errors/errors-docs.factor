USING: assocs help.markup help.syntax kernel math sequences
strings ;
IN: source-files.errors

ARTICLE: "source-files.errors" "Source file errors"
"The " { $vocab-link "source-files.errors" } " vocabulary tracks errors associated with source files and definitions, such as compiler, lint, and test errors."
$nl
"Source file error class and accessors:"
{ $subsections
    source-file-error
    new-source-file-error
    error-file
    error-line
    error-type
}
"Grouping and sorting errors:"
{ $subsections
    group-by-source-file
    sort-errors
}
"Registering and querying error types:"
{ $subsections
    error-type-holder
    error-types
    define-error-type
    error-icon-path
    error-counts
    error-summary
    all-errors
}
"Removing recorded errors:"
{ $subsections
    delete-file-errors
    delete-definition-errors
}
"Observing error changes:"
{ $subsections
    error-observers
    add-error-observer
    remove-error-observer
    notify-error-observers
    errors-changed
} ;

ABOUT: "source-files.errors"

HELP: source-file-error
{ $class-description "Wraps an error together with its associated source file location and definition asset. Instances have the following slots:"
    { $slots
        { "error" "the underlying error object" }
        { "asset" "the definition or object associated with the error" }
        { "path" { "the source file path string, or " { $link f } } }
        { "line#" { "the 1-based line number in the source file, or " { $link f } } }
    }
} ;

HELP: error-type-holder
{ $description "A definition of a class of errors"
  $nl
  "Instances contain the following slots:"
  { $slots
    { "type" { "symbol representing the error type." } }
    { "word" { "name of the word that lists all errors of this error type." } }
    { "plural" { "pluralized description of this error type." } }
    { "icon" { "path to an icon image representing this error type." } }
    { "quot" { "quotation that produces a list of all errors of this type." } }
    { "forget-quot" { "a quotation that removes errors of this type for a given word." } }
    { "fatal?" { "whether the error is fatal or not. default " { $link t } "." } }
  }
} ;

HELP: error-types
{ $var-description "An association list mapping error type symbols to " { $link error-type-holder } " instances." } ;

HELP: error-type
{ $values { "error" "an error" } { "type" "an error type symbol" } }
{ $contract "Outputs the error type symbol registered via " { $link define-error-type } " for " { $snippet "error" } "." } ;

HELP: error-icon-path
{ $values { "type" "an error type symbol" } { "icon" string } }
{ $description "Looks up the icon image path for error type " { $snippet "type" } " in " { $link error-types } "." } ;

HELP: error-counts
{ $values { "alist" "error types and counts" } }
{ $description "Outputs an alist of error types and counts of the number of errors of that type. Only fatal errors and counts > 0 are included." } ;

HELP: error-summary
{ $description "Prints a summary of all fatal errors currently recorded, showing the inspection word and error count for each error type returned by " { $link error-counts } "." } ;

HELP: define-error-type
{ $values { "error-type" error-type-holder } }
{ $description "Registers a new error type." } ;

HELP: all-errors
{ $values { "errors" sequence } }
{ $description "Lists all errors in the system." } ;

HELP: error-file
{ $values { "error" "an error" } { "file" "a file path" } }
{ $description "File in which the error occurred." } ;

HELP: error-line
{ $values { "error" "an error" } { "line" { $maybe integer } } }
{ $contract "Outputs the line number at which " { $snippet "error" } " occurred, or " { $link f } " if unknown." } ;

HELP: group-by-source-file
{ $values { "errors" { $sequence source-file-error } } { "assoc" assoc } }
{ $description "Groups " { $snippet "errors" } " into an assoc mapping each source file path to a sequence of errors in that file." } ;

HELP: sort-errors
{ $values { "errors" assoc } { "alist" "an association list" } }
{ $description "Sorts an assoc mapping source file paths to sequences of errors (as returned by " { $link group-by-source-file } ") by line number within each file and by file path." } ;

HELP: new-source-file-error
{ $values
  { "error" "an error" }
  { "asset" "an asset that contains the error" }
  { "class" "a tuple class deriving source-file-error" }
  { "source-file-error" source-file-error }
}
{ $description "Creates a new " { $link source-file-error } " instance." } ;

HELP: error-observers
{ $var-description "Stores a sequence of observer objects notified via " { $link errors-changed } " when the set of source file errors changes." } ;

HELP: errors-changed
{ $values { "observer" object } }
{ $contract "Notifies " { $snippet "observer" } " that the set of recorded source file errors has changed." } ;

HELP: add-error-observer
{ $values { "observer" object } }
{ $description "Adds " { $snippet "observer" } " to " { $link error-observers } "." } ;

HELP: remove-error-observer
{ $values { "observer" object } }
{ $description "Removes " { $snippet "observer" } " from " { $link error-observers } "." } ;

HELP: notify-error-observers
{ $description "Calls " { $link errors-changed } " on every observer registered in " { $link error-observers } "." } ;

HELP: delete-file-errors
{ $values { "seq" sequence } { "file" string } { "type" "an error type symbol" } }
{ $description "Removes in-place from " { $snippet "seq" } " all errors matching " { $snippet "file" } " and " { $snippet "type" } ", and notifies error observers." } ;

HELP: delete-definition-errors
{ $values { "definition" "a definition specifier" } }
{ $description "Removes all recorded errors associated with " { $snippet "definition" } " by calling each registered error type's " { $snippet "forget-quot" } "." } ;
