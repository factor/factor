! Copyright (C) 2004, 2005 Mackenzie Straight.
! Copyright (C) 2006, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien alien.accessors alien.data byte-arrays
combinators destructors kernel libc locals math math.order
math.private sequences sequences.private typed ;
IN: io.buffers

TUPLE: buffer
{ size fixnum }
{ ptr alien }
{ fill fixnum }
{ pos fixnum }
disposed ;

: <buffer> ( n -- buffer )
    dup malloc 0 0 f buffer boa ; inline

M: buffer dispose* ptr>> free ; inline

TYPED: buffer-reset ( n: fixnum buffer: buffer -- )
    swap >>fill 0 >>pos drop ; inline

TYPED: buffer-capacity ( buffer: buffer -- n )
    [ size>> ] [ fill>> ] bi fixnum-fast ; inline

TYPED: buffer-empty? ( buffer: buffer -- ? )
    fill>> zero? ; inline

TYPED: buffer-consume ( n: fixnum buffer: buffer -- )
    [ fixnum+fast ] change-pos
    dup [ pos>> ] [ fill>> ] bi <
    [ 0 >>pos 0 >>fill ] unless drop ; inline

TYPED: buffer-peek ( buffer: buffer -- byte )
    [ ptr>> ] [ pos>> ] bi alien-unsigned-1 ; inline

TYPED: buffer-pop ( buffer: buffer -- byte )
    [ buffer-peek ] [ 1 swap buffer-consume ] bi ; inline

TYPED: buffer-length ( buffer: buffer -- n )
    [ fill>> ] [ pos>> ] bi fixnum-fast ; inline

TYPED: buffer@ ( buffer: buffer -- alien )
    [ pos>> ] [ ptr>> ] bi <displaced-alien> ; inline

TYPED: buffer-read-unsafe ( n: fixnum buffer: buffer -- n ptr )
    [ 0 max ] dip [ buffer-length min ] keep
    [ buffer@ ] [ buffer-consume ] 2bi ; inline

TYPED: buffer-read ( n: fixnum buffer: buffer -- byte-array )
    buffer-read-unsafe swap memory>byte-array ; inline

TYPED: buffer-read-into ( dst n: fixnum buffer: buffer -- count )
    buffer-read-unsafe swap [
        pick c-ptr? [
            memcpy
        ] [
            spin
            [ swap alien-unsigned-1 ]
            [ set-nth-unsafe ] bi-curry*
            [ bi ] 2curry each-integer
        ] if
    ] keep ; inline

TYPED: buffer-end ( buffer: buffer -- alien )
    [ fill>> ] [ ptr>> ] bi <displaced-alien> ; inline

TYPED: buffer+ ( n: fixnum buffer: buffer -- )
    [ fixnum+fast ] change-fill drop ; inline

TYPED: buffer-write ( c-ptr n buffer: buffer -- )
    [ buffer-end -rot memcpy ] [ buffer+ ] 2bi ; inline

TYPED: buffer-write1 ( byte: fixnum buffer: buffer -- )
    [ [ ptr>> ] [ fill>> ] bi set-alien-unsigned-1 ]
    [ 1 swap buffer+ ] bi ; inline

<PRIVATE

:: buffer-find-1 ( sep buffer -- n/f )
    sep fixnum? [ sep 0 fixnum>= [ sep 255 fixnum<= ] [ f ] if ] [ f ] if [
        buffer buffer-length :> len
        len 0 fixnum> [
            buffer buffer@ :> start
            start sep len memchr [
                alien-address start alien-address - >fixnum
            ] [ f ] if*
        ] [ f ] if
    ] [ f ] if ; inline

:: (buffer-find-2) ( sep0 sep1 ptr pos fill -- n/f )
    pos fill fixnum< [
        ptr pos alien-unsigned-1 :> b
        b sep0 eq? b sep1 eq? or [ pos ] [
            sep0 sep1 ptr pos 1 fixnum+fast fill (buffer-find-2)
        ] if
    ] [ f ] if ; inline recursive

:: buffer-find-2 ( sep0 sep1 buffer -- n/f )
    buffer pos>> :> pos
    sep0 sep1 buffer ptr>> pos buffer fill>> (buffer-find-2)
    [ pos fixnum-fast ] [ f ] if* ; inline

: buffer-find-n ( seps buffer -- n/f )
    [
        swap [ [ pos>> ] [ fill>> ] [ ptr>> ] tri ] dip
        [ swap alien-unsigned-1 ] [ member-eq? ] bi-curry*
        compose find-integer-from
    ] [
        [ pos>> fixnum-fast ] curry [ f ] if*
    ] bi ; inline

PRIVATE>

TYPED: buffer-find ( seps buffer: buffer -- n/f )
    over length {
        { 0 [ 2drop f ] }
        { 1 [ [ first-unsafe ] dip buffer-find-1 ] }
        { 2 [ [ first2-unsafe ] dip buffer-find-2 ] }
        [ drop buffer-find-n ]
    } case ;

<PRIVATE

: search-buffer-until ( seps buffer -- buffer n/f )
    [ buffer-find ] 1check ; inline

: finish-buffer-until ( buffer n -- byte-array sep/f )
    [
        dup 0 fixnum>
        [ over buffer-read ]
        [ drop B{ } ] if
        swap buffer-pop
    ] [
        [ buffer-length ] keep
        over 0 fixnum>
        [ buffer-read ] [ 2drop B{ } ] if
        f
    ] if* ; inline

PRIVATE>

TYPED: buffer-read-until ( seps buffer: buffer -- byte-array sep/f )
    search-buffer-until
    finish-buffer-until ;
