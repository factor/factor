USING: help.markup help.syntax io.backend io.directories
io.files io.pathnames.private kernel math sequences strings
system ;
IN: io.pathnames

HELP: cross-platform-path-separator
{ $values { "value" string } }
{ $description "The canonical cross-platform path separator string (" { $snippet "\"/\"" } ")." } ;

HELP: path-separator
{ $values { "string" string } }
{ $description "Outputs the platform-specific path separator string: " { $snippet "\"\\\\\"" } " on Windows and " { $snippet "\"/\"" } " on Unix." } ;

HELP: path-separator?
{ $values { "ch" "a code point" } { "?" boolean } }
{ $description "Tests if the code point is a platform-specific path separator." }
{ $examples
    "On Unix:"
    { $example "USING: io.pathnames prettyprint ;" "CHAR: / path-separator? ." "t" }
} ;

HELP: trim-tail-separators
{ $values { "string" string } { "string'" string } }
{ $description "Removes trailing path separator characters from " { $snippet "string" } "." } ;

HELP: trim-head-separators
{ $values { "string" string } { "string'" string } }
{ $description "Removes leading path separator characters from " { $snippet "string" } "." } ;

HELP: last-path-separator
{ $values { "path" "a pathname string" } { "n" { $maybe integer } } { "?" { $maybe "a code point" } } }
{ $description "Finds the last path separator character in " { $snippet "path" } ", returning its index and code point, or " { $link f } " and " { $link f } " if no path separator is present." } ;

HELP: no-parent-directory
{ $error-description "Thrown by " { $link parent-directory } " or " { $link append-path } " when a pathname has no resolvable parent directory (for example, " { $snippet "\"\"" } ", " { $snippet "\".\"" } ", or " { $snippet "\"..\"" } ")." } ;

HELP: parent-directory
{ $values { "path" "a pathname string" } { "parent" "a pathname string" } }
{ $description "Strips the last component off a pathname." }
{ $examples { $example "USING: io io.pathnames ;" "\"/etc/passwd\" parent-directory print" "/etc/" } } ;

HELP: file-name
{ $values { "path" "a pathname string" } { "string" string } }
{ $description "Outputs the last component of a pathname string." }
{ $examples
    { $example "USING: io.pathnames prettyprint ;" "\"/usr/bin/gcc\" file-name ." "\"gcc\"" }
    { $example "USING: io.pathnames prettyprint ;" "\"/usr/libexec/awk/\" file-name ." "\"awk\"" }
} ;

HELP: file-extension
{ $values { "path" "a pathname string" } { "extension" string } }
{ $description "Outputs the extension of " { $snippet "path" } ", or " { $link f } " if the filename has no extension." }
{ $examples
    { $example "USING: io.pathnames prettyprint ;" "\"/usr/bin/gcc\" file-extension ." "f" }
    { $example "USING: io.pathnames prettyprint ;" "\"/home/csi/gui.vbs\" file-extension ." "\"vbs\"" }
} ;

HELP: file-stem
{ $values { "path" "a pathname string" } { "stem" string } }
{ $description "Outputs the " { $link file-name } " of " { $snippet "path" } " with the file extension removed, if any." }
{ $examples
    { $example "USING: io.pathnames prettyprint ;" "\"/usr/bin/gcc\" file-stem ." "\"gcc\"" }
    { $example "USING: io.pathnames prettyprint ;" "\"/home/csi/gui.vbs\" file-stem ." "\"gui\"" }
} ;

HELP: has-file-extension?
{ $values { "path" "a pathname string" } { "?" boolean } }
{ $description "Tests whether " { $snippet "path" } " does not end with a path separator and its " { $link file-name } " contains a period (" { $snippet "\".\"" } ")." } ;

{ file-name file-stem file-extension has-file-extension? } related-words

HELP: path-components
{ $values { "path" "a pathnames string" } { "seq" sequence } }
{ $description "Splits a pathname on the " { $link path-separator } " into its its component strings." } ;

HELP: append-relative-path
{ $values { "path1" "a pathname string" } { "path2" "a pathname string" } { "path" "a pathname string" } }
{ $description "Joins " { $snippet "path1" } " and " { $snippet "path2" } " with a single " { $snippet "\"/\"" } " separator after trimming trailing separators from " { $snippet "path1" } " and leading separators from " { $snippet "path2" } "." } ;

HELP: append-path
{ $values { "path1" "a pathname string" } { "path2" "a pathname string" } { "path" "a pathname string" } }
{ $description "Appends " { $snippet "path1" } " and " { $snippet "path2" } " to form a pathname." }
{ $examples
    { $unchecked-example "USING: io.pathnames prettyprint ;
\"first\" \"second.txt\" append-path ."
"\"first/second.txt\""
    }
} ;

HELP: 3append-path
{ $values { "path" "a pathname string" } { "chunk1" "a pathname string" } { "chunk2" "a pathname string" } { "path'" "a pathname string" } }
{ $description "Appends " { $snippet "chunk1" } " and " { $snippet "chunk2" } " to " { $snippet "path" } " in turn using " { $link append-path } "." } ;

HELP: prepend-path
{ $values { "path1" "a pathname string" } { "path2" "a pathname string" } { "path" "a pathname string" } }
{ $description "Prepends " { $snippet "path2" } " and " { $snippet "path1" } " to form a pathname." }
{ $examples
    { $unchecked-example "USING: io.pathnames prettyprint ;
\"second.txt\" \"first\" prepend-path ."
"\"first/second.txt\""
    }
} ;

{ append-path 3append-path prepend-path append-relative-path } related-words

HELP: absolute-path?
{ $values { "path" "a pathname string" } { "?" boolean } }
{ $description "Tests if a pathname is absolute. Examples of absolute pathnames are " { $snippet "/foo/bar" } " on Unix and " { $snippet "c:\\foo\\bar" } " on Windows." } ;

HELP: windows-absolute-path?
{ $values { "path" "a pathname string" } { "?" boolean } }
{ $description "Tests if a pathname is absolute on Windows. Examples of absolute pathnames on Windows are " { $snippet "c:\\foo\\bar" } " and " { $snippet "\\\\?\\c:\\foo\\bar" } " for absolute Unicode pathnames." } ;

HELP: root-directory?
{ $values { "path" "a pathname string" } { "?" boolean } }
{ $description "Tests if a pathname is a root directory. Examples of root directory pathnames are " { $snippet "/" } " on Unix and " { $snippet "c:\\" } " on Windows." } ;

{ absolute-path? windows-absolute-path? root-directory? } related-words

HELP: site-resource-path
{ $values { "path" "a pathname string" } { "newpath" "a pathname string" } }
{ $description "Resolve a path relative to the Factor installation directory." } ;

HELP: user-resource-path
{ $values { "path" "a pathname string" } { "newpath" "a pathname string" } }
{ $description "Resolve a path relative to the user's " { $snippet "HOME/.factor" } " directory." } ;

HELP: work-directory
{ $description "The configured work vocabulary directory, or f to use the installation's work directory. Set this to an absolute directory path in .factor-rc before loading user vocabularies. Changing it does not move source files or reload already loaded vocabularies." }
{ $examples { $code "\"~/factor-work\" absolute-path work-directory set-global" } } ;

HELP: work-path
{ $values { "path" "a pathname string" } { "newpath" "a pathname string" } }
{ $description "Resolves a relative path under " { $link work-directory } ", defaulting to " { $snippet "resource:work" } ". The " { $snippet "work:" } " prefix uses this directory." } ;

HELP: home-path
{ $values { "path" "a pathname string" } { "newpath" "a pathname string" } }
{ $description "Resolves a relative path under the user's " { $link home } " directory." } ;

HELP: vocab-path
{ $values { "path" "a pathname string" } { "newpath" "a pathname string" } }
{ $contract "Resolves a relative pathname (used for the " { $snippet "vocab:" } " prefix) against the configured vocabulary roots." } ;

HELP: pathname
{ $class-description "Class of path name objects. Path name objects can be created by calling " { $link <pathname> } "." } ;

HELP: normalize-path
{ $values { "path" "a pathname string" } { "path'" "a new pathname string" } }
{ $description "Prepends the " { $link current-directory } " to the pathname, resolves a " { $snippet "resource:" } " or " { $snippet "vocab:" } " prefix, if present (see " { $link "io.pathnames.special" } "). Also converts the path into a UNC path on Windows." }
{ $notes "High-level words, such as " { $link <file-reader> } " and " { $link delete-file } " call this word for you. It only needs to be called directly when passing pathnames to C functions or external processes. This is because Factor does not use the operating system's notion of a current directory, and instead maintains its own dynamically-scoped " { $link current-directory } " variable." }
{ $notes "On Windows NT platforms, this word prepends the Unicode path prefix." }
{ $examples
  "For example, if you create a file named " { $snippet "data.txt" } " in the current directory, and wish to pass it to a process, you must normalize it:"
  { $code
    "\"1 2 3\" \"data.txt\" ascii set-file-contents"
    "\"munge\" \"data.txt\" normalize-path 2array run-process"
  }
} ;

HELP: absolute-path
{ $values
    { "path" "a pathname string" }
    { "path'" "a pathname string" }
}
{ $description "Prepends the " { $link current-directory } " to the pathname and resolves a " { $snippet "resource:" } ", " { $snippet "~" } " or " { $snippet "vocab:" } " prefix, if present (see " { $link "io.pathnames.special" } ")." }
{ $notes "This word is exactly the same as " { $link normalize-path } ", except on Windows NT platforms, where it does not prepend the Unicode path prefix. Most code should call " { $link normalize-path } " instead." } ;

HELP: resolve-symlinks
{ $values { "path" "a pathname string" } { "path'" "a new pathname string" } }
{ $description "Outputs a path where none of the path components are symlinks. This word is useful for determining the actual path on disk where a file is stored; the root of this absolute path is a mount point in the file-system." }
{ $notes "Most code should not need to call this word except in very special circumstances. One use case is finding the actual file-system on which a file is stored." } ;

HELP: <pathname>
{ $values { "string" "a pathname string" } { "pathname" pathname } }
{ $description "Creates a new " { $link pathname } "." } ;

HELP: >pathname
{ $values { "obj" object } { "pathname" pathname } }
{ $description "Wraps " { $snippet "obj" } " in a " { $link pathname } " presentation if it is not already an instance of " { $link pathname } "." } ;

HELP: pathname>
{ $values { "pathname" object } { "obj" object } }
{ $description "Extracts the underlying pathname string if " { $snippet "pathname" } " is an instance of " { $link pathname } ", otherwise leaves it unchanged." } ;

HELP: root-path*
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $description "If " { $snippet "path" } " is absolute, returns its root prefix up to and including the first path separator; otherwise returns " { $snippet "path" } " unchanged." } ;

HELP: root-path
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $contract "OS hook returning the root prefix of an absolute pathname (removing any Windows Unicode path prefix first on Windows). Defaults to " { $link root-path* } "." } ;

HELP: relative-path*
{ $values { "path" "a pathname string" } { "relative-path" "a pathname string" } }
{ $description "If " { $snippet "path" } " is absolute, removes its root prefix up to and including the first path separator; otherwise returns " { $snippet "path" } " unchanged." } ;

HELP: relative-path
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $contract "OS hook returning the relative portion of a pathname after its root prefix (removing any Windows Unicode path prefix first on Windows). Defaults to " { $link relative-path* } "." } ;

HELP: canonicalize-path*
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $description "Lexically canonicalizes " { $snippet "path" } " by resolving " { $snippet "\".\"" } " and " { $snippet "\"..\"" } " components, collapsing redundant separators, and joining components with " { $link cross-platform-path-separator } "." } ;

HELP: canonicalize-path
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $contract "I/O backend hook that lexically canonicalizes " { $snippet "path" } " (removing any Windows Unicode path prefix before calling " { $link canonicalize-path* } " on Windows)." } ;

HELP: canonicalize-drive
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $contract "I/O backend hook that normalizes the drive letter of a Windows absolute path to uppercase. On non-Windows platforms, returns " { $snippet "path" } " unchanged." } ;

HELP: canonicalize-path-full
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $contract "I/O backend hook that fully canonicalizes " { $snippet "path" } " by calling " { $link canonicalize-path } " and " { $link canonicalize-drive } ", and converting separators to backslashes via " { $link >windows-path } " on Windows." } ;

HELP: >windows-path
{ $values { "path" "a pathname string" } { "path'" "a pathname string" } }
{ $description "Replaces all forward slash (" { $snippet "\"/\"" } ") characters in " { $snippet "path" } " with backslash (" { $snippet "\"\\\\\"" } ") characters." } ;

HELP: home
{ $values { "dir" string } }
{ $description "Outputs the user's home directory." }
{ $examples
    { $unchecked-example "USING: io.pathnames prettyprint ;"
                "home ."
                "\"/home/factor-user\""
    }
} ;

ARTICLE: "io.pathnames.special" "Special pathnames"
"If a pathname begins with " { $snippet "resource:" } ", it is resolved relative to the directory containing the current image (see " { $link image-path } ")."
$nl
"If a pathname begins with " { $snippet "vocab:" } ", then it will be searched for in all current vocabulary roots (see " { $link "add-vocab-roots" } ")."
$nl
"If a pathname begins with " { $snippet "work:" } ", it is resolved under the configurable " { $link work-directory } ", defaulting to resource:work. This is the root used by scaffold-work and the default work vocabulary search path."
$nl
"If a pathname begins with " { $snippet "~" } ", it will be searched for in the home directory. Subsequent tildes in the pathname will be construed as literal tilde path or filenames and will not be treated specially. To access a filename named " { $snippet "~" } ", you must construct a path to reference the filename, even if it's within the current directory such as " { $snippet "./~" } "."
{ $subsections
    site-resource-path
    user-resource-path
    work-directory
    work-path
    home-path
    vocab-path
} ;

ARTICLE: "io.pathnames.presentations" "Pathname presentations"
"Pathname presentations are objects that wrap a pathname string. Clicking a pathname presentation in the UI brings up the file in one of the supported editors. See " { $link "editor" } " for more details."
{ $subsections
    pathname
    <pathname>
    >pathname
    pathname>
}
"Literal pathname presentations:"
{ $subsections POSTPONE: P" }
"Many words that accept pathname strings can also work on pathname presentations." ;

ARTICLE: "io.pathnames" "Pathnames"
"Pathnames are strings that refer to a file on disk. Pathname semantics are platform-specific, and Factor makes no attempt to abstract away the differences. Note that on Windows, both forward and backward slashes are accepted as directory separators."
$nl
"Path separators:"
{ $subsections
    cross-platform-path-separator
    path-separator
    path-separator?
    trim-head-separators
    trim-tail-separators
    last-path-separator
}
"Pathname introspection and predicates:"
{ $subsections
    absolute-path?
    root-directory?
    parent-directory
    no-parent-directory
    file-name
    file-stem
    file-extension
    has-file-extension?
    path-components
    root-path
    root-path*
    relative-path
    relative-path*
}
"Appending pathnames:"
{ $subsections
    prepend-path
    append-path
    3append-path
    append-relative-path
}
"Normalizing and canonicalizing pathnames:"
{ $subsections
    normalize-path
    absolute-path
    resolve-symlinks
    canonicalize-path
    canonicalize-path*
    canonicalize-drive
    canonicalize-path-full
    >windows-path
}
"Additional topics:"
{ $subsections "io.pathnames.presentations" "io.pathnames.special" } ;

ABOUT: "io.pathnames"
