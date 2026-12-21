! Copyright (C) 2012 Joe Groff.
! See https://factorcode.org/license.txt for BSD license.
USING: combinators init io.directories io.pathnames kernel
namespaces system vocabs ;
IN: io.files.temp

HOOK: default-temp-directory os ( -- path )

SYMBOL: current-temp-directory

: temp-directory ( -- path )
    current-temp-directory get [
        default-temp-directory dup make-directories
        dup current-temp-directory set-global
    ] unless* ;

: temp-file ( name -- path )
    temp-directory prepend-path ;

: with-temp-directory ( quot -- )
    [ temp-directory ] dip with-directory ; inline

HOOK: default-cache-directory os ( -- path )

SYMBOL: current-cache-directory

: cache-directory ( -- path )
    current-cache-directory get [
        default-cache-directory dup make-directories
        dup current-cache-directory set-global
    ] unless* ;

: cache-file ( name -- path )
    cache-directory prepend-path ;

: with-cache-directory ( quot -- )
    [ cache-directory ] dip with-directory ; inline

{
    { [ os windows? ] [ "io.files.temp.windows" ] }
    { [ os unix? ] [ "io.files.temp.unix" ] }
} cond require

STARTUP-HOOK: [
    f current-temp-directory set-global
    f current-cache-directory set-global
]
