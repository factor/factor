USING: help.markup help.syntax ;
IN: alien.libraries.finder.freebsd

ARTICLE: "alien.libraries.finder.freebsd" "FreeBSD native library finder"
"The " { $vocab-link "alien.libraries.finder.freebsd" } " vocabulary implements native library lookup on FreeBSD for alien.libraries.finder. It parses output from /sbin/ldconfig -r to locate matching shared library paths." ;

ABOUT: "alien.libraries.finder.freebsd"
