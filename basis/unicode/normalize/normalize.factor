! Copyright (C) 2008 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays ascii combinators
combinators.short-circuit hints kernel locals math math.order
sbufs sequences sorting.insertion strings unicode.data vectors ;
IN: unicode.normalize

<PRIVATE
! Conjoining Jamo behavior
CONSTANT: hangul-base 0xAC00
CONSTANT: hangul-end 0xD7A3
CONSTANT: initial-base 0x1100
CONSTANT: medial-base 0x1161
CONSTANT: final-base 0x11A7

CONSTANT: initial-count 19
CONSTANT: medial-count 21
CONSTANT: final-count 28

: ?between? ( n/f from to -- ? )
    pick [ between? ] [ 3drop f ] if ; inline

: hangul? ( ch -- ? )
    hangul-base hangul-end ?between? ; inline

! Standard Unicode 3.12 composable Jamo ranges (LPart, VPart, TPart)
: compose-l? ( ch -- ? )
    0x1100 0x1112 ?between? ; inline

: compose-v? ( ch -- ? )
    0x1161 0x1175 ?between? ; inline

: compose-t? ( ch -- ? )
    0x11A8 0x11C2 ?between? ; inline

! UAX #29 Hangul Jamo ranges (used by unicode.breaks)
: jamo? ( ch -- ? )
    {
        [ 0x1100 0x11FF ?between? ] ! Hangul Jamo
        [ 0xA960 0xA97F ?between? ] ! Hangul Jamo Extended-A
        [ 0xD7B0 0xD7FF ?between? ] ! Hangul Jamo Extended-B
    } 1|| ; inline

: initial? ( ch -- ? )
    {
        [ 0x1100 0x115F ?between? ]
        [ 0xA960 0xA97C ?between? ]
    } 1|| ; inline

: medial? ( ch -- ? )
    {
        [ 0x1160 0x11A7 ?between? ]
        [ 0xD7B0 0xD7C6 ?between? ]
    } 1|| ; inline

: final? ( ch -- ? )
    {
        [ 0x11A8 0x11FF ?between? ]
        [ 0xD7CB 0xD7FB ?between? ]
    } 1|| ; inline

: hangul>jamo ( hangul -- jamo-string )
    hangul-base - final-count /mod final-base +
    [
        medial-count /mod medial-base +
        [ initial-base + ] dip
    ] dip
    dup final-base = [ drop 2array ] [ 3array ] if ;

: jamo>hangul ( initial medial final -- hangul )
    [
        [ initial-base - medial-count * ] dip
        medial-base - + final-count *
    ] dip final-base - + hangul-base + ;

! Normalization -- Decomposition

: reorder-slice ( string start -- slice done? )
    2dup swap [ non-starter? not ] find-from drop
    [ [ over length ] unless* rot <slice> ] keep not ; inline

: reorder-next ( string i -- new-i done? )
    over [ non-starter? ] find-from drop [
        reorder-slice
        [ dup [ combining-class ] insertion-sort to>> 1 + ] dip
    ] [ length t ] if* ; inline

: reorder-loop ( string start -- )
    dupd reorder-next [ 2drop ] [ reorder-loop ] if ; inline recursive

: reorder ( string -- )
    0 reorder-loop ;

: reorder-back ( string i -- )
    over [ non-starter? not ] find-last-from drop ?1+ reorder-next 2drop ;

:: decompose ( string quot -- decomposed )
    string length <sbuf> :> out
    string [
        >fixnum dup ascii? [ out push ] [
            dup hangul? [ hangul>jamo out push-all ]
            [ dup quot call or? [ out push-all ] [ out push ] if ] if
        ] if
    ] each
    out "" like dup reorder ; inline

: with-string ( str quot -- str )
    [ dup string? [ >string ] unless ] dip
    over aux>> [ call ] [ drop ] if ; inline

: (nfd) ( string -- nfd )
    [ canonical-entry ] decompose ;

HINTS: (nfd) string ;

: (nfkd) ( string -- nfkd )
    [ compatibility-entry ] decompose ;

HINTS: (nfkd) string ;

! Normalization -- Composition

: initial-medial? ( str i -- ? )
    { [ swap nth compose-l? ] [ 1 + swap ?nth compose-v? ] } 2&& ; inline

: --final? ( str i -- ? )
    2 + swap ?nth compose-t? ; inline

:: compose-jamo ( out str i -- i' )
    str i initial-medial? [
        str i --final? [
            i str nth
            i 1 + str nth
            i 2 + str nth
            jamo>hangul out push
            i 3 +
        ] [
            i str nth
            i 1 + str nth
            final-base
            jamo>hangul out push
            i 2 +
        ] if
    ] [
        i str nth out push
        i 1 +
    ] if ; inline

TUPLE: compose-state i str char after last-class ;

: get-str ( state i -- ch )
    swap [ i>> + ] [ str>> ] bi ?nth ; inline
: current ( state -- ch ) 0 get-str ; inline
: to ( state -- state ) [ 1 + ] change-i ; inline
: push-after ( ch state -- state ) [ ?push ] change-after ; inline

:: try-compose ( state new-char current-class -- state )
    state last-class>> current-class =
    [ new-char state push-after ] [
        state char>> new-char combine-chars
        [ state swap >>char ] [
            new-char state push-after
            current-class >>last-class
        ] if*
    ] if ; inline

DEFER: compose-iter

: try-noncombining ( state char -- state )
    [ drop ] [ [ char>> ] dip combine-chars ] 2bi
    [ >>char to f >>last-class compose-iter ] when* ; inline recursive

: compose-iter ( state -- state )
    dup current [
        dup combining-class dup zero? [
            drop dup combine-second-starter? [
                over last-class>>
                [ drop ] [ try-noncombining ] if
            ] [ drop ] if
        ] [
            try-compose to compose-iter
        ] if
    ] when* ; inline recursive

:: compose-combining ( out ch str i -- i' )
    compose-state new
        i >>i
        str >>str
        ch >>char
    compose-iter :> st
    st char>> out push
    st after>> [ out push-all ] when*
    st i>> ; inline

: combinable-follower? ( char/f -- ? )
    [ dup 0x0300 < [ drop f ] [ dup combining-class zero? [ combine-second-starter? ] [ drop t ] if ] if ]
    [ f ] if* ; inline

:: (compose) ( out str i -- )
    i str ?nth [| ch |
        {
            { [ ch compose-l? ] [ out str i compose-jamo ] }
            { [ ch non-starter? ] [ ch out push i 1 + ] }
            { [ i 1 + str ?nth combinable-follower? ] [ out ch str i 1 + compose-combining ] }
            [ ch out push i 1 + ]
        } cond
        out str rot (compose)
    ] when* ; inline recursive

:: combine ( str -- comp )
    str length <sbuf> :> out
    out str 0 (compose)
    out "" like ;

HINTS: combine string ;

PRIVATE>
