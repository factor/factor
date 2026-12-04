USING: help.markup help.syntax ;
IN: elevate.unix

ARTICLE: "elevate.unix" "Unix elevated permissions backend"
"The " { $vocab-link "elevate.unix" } " vocabulary implements the Unix backend for elevated permissions as part of the elevate cross-platform API. It checks root status via user IDs, lowers POSIX privileges, and runs or replaces processes using sudo." ;

ABOUT: "elevate.unix"
