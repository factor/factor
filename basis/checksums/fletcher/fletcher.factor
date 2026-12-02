! Copyright (C) 2013 John Benediktsson
! See https://factorcode.org/license.txt for BSD license

USING: accessors checksums endian kernel locals math math.order
sequences ;

IN: checksums.fletcher

SINGLETON: fletcher-16
SINGLETON: fletcher-32
SINGLETON: fletcher-64

<PRIVATE

TUPLE: fletcher-state < checksum-state
    { c0 integer }
    { c1 integer }
    { word-bytes fixnum }
    { half-bits fixnum }
    { modulus integer } ;

:: read-le-word ( bytes off n -- w )
    0 :> w!
    n <iota> [| j |
        off j + bytes nth j 8 * shift w bitor w!
    ] each
    w ; inline

:: fletcher-consume ( state data -- state )
    data length :> len
    len 0 > [
        state word-bytes>> :> wb
        state modulus>> :> m
        state c0>> :> c0!
        state c1>> :> c1!
        state bytes>> :> buf
        0 :> pos!
        buf length 0 > [
            wb buf length - len min :> need
            0 need data <slice> buf push-all
            need pos!
            buf length wb = [
                c0 buf 0 wb read-le-word + m mod c0!
                c1 c0 + m mod c1!
                buf delete-all
            ] when
        ] when
        [ pos wb + len <= ] [
            c0 data pos wb read-le-word + m mod c0!
            c1 c0 + m mod c1!
            pos wb + pos!
        ] while
        pos len < [
            pos len data <slice> buf push-all
        ] when
        c0 state c0<<
        c1 state c1<<
    ] when
    state ;

: <fletcher-state> ( checksum k -- state )
    [ fletcher-state new-checksum-state swap >>checksum ]
    [
        [ 16 / >>word-bytes ]
        [ 2 / [ >>half-bits ] [ 2^ 1 - >>modulus ] bi ] bi
    ] bi* 0 >>c0 0 >>c1 ;

PRIVATE>

M: fletcher-16 initialize-checksum-state 16 <fletcher-state> ;
M: fletcher-32 initialize-checksum-state 32 <fletcher-state> ;
M: fletcher-64 initialize-checksum-state 64 <fletcher-state> ;

M: fletcher-state add-checksum-bytes
    fletcher-consume ;

M:: fletcher-state get-checksum ( state -- value )
    state c0>> :> c0!
    state c1>> :> c1!
    state modulus>> :> m
    state bytes>> :> buf
    buf empty? [
        c0 buf le> + m mod c0!
        c1 c0 + m mod c1!
    ] unless
    c1 state half-bits>> shift c0 bitor ;

M: fletcher-16 checksum-bytes [ swap add-checksum-bytes get-checksum ] with-checksum-state ;
M: fletcher-32 checksum-bytes [ swap add-checksum-bytes get-checksum ] with-checksum-state ;
M: fletcher-64 checksum-bytes [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: fletcher-16 checksum-stream [ swap add-checksum-stream get-checksum ] with-checksum-state ;
M: fletcher-32 checksum-stream [ swap add-checksum-stream get-checksum ] with-checksum-state ;
M: fletcher-64 checksum-stream [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: fletcher-16 checksum
INSTANCE: fletcher-32 checksum
INSTANCE: fletcher-64 checksum
