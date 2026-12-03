USING: help.markup help.syntax ;
IN: environment.unix

ARTICLE: "environment.unix" "Unix environment variables implementation"
"The " { $vocab-link "environment.unix" } " vocabulary implements Unix environment variable access and modification via libc FFI calls to getenv, setenv, unsetenv, and environ." ;

ABOUT: "environment.unix"
