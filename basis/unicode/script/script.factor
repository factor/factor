! Copyright (C) 2008 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: arrays assocs byte-arrays kernel literals locals math.parser
ranges sequences sequences.private sets simple-flat-file sorting
splitting unicode.data.private ;
IN: unicode.script

<PRIVATE

CONSTANT: script-tables $[ 3 f <array> ]

:: init-script-tables ( -- )
    "vocab:unicode/Scripts.txt" load-data-file :> rows
    rows values members sort "Unknown" prefix :> script-names
    script-names H{ } zip-index-as :> script-ids
    0x110000 <byte-array> :> table
    rows [| row |
        row first ".." split1 [ dup ] unless* [ hex> ] bi@ :> ( lo hi )
        row second script-ids at :> sid
        lo hi [a..b] [ sid swap table set-nth-unsafe ] each
    ] each
    table build-stage-table :> ( s1 s2 )
    script-names 0 script-tables set-nth
    s1 1 script-tables set-nth
    s2 2 script-tables set-nth ;

init-script-tables

PRIVATE>

: scripts ( -- seq )
    0 script-tables nth-unsafe ; inline

: (script-of) ( char -- script )
    1 script-tables nth-unsafe
    2 script-tables nth-unsafe
    stage-lookup scripts nth-unsafe ; inline
