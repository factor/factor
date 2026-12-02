! Copyright (C) 2013 John Benediktsson
! See https://factorcode.org/license.txt for BSD license

USING: accessors alien.accessors alien.data byte-arrays checksums
combinators endian kernel kernel.private locals math math.bitwise
math.order sequences sequences.private ;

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

: f16-ba-chunk ( c0 c1 data i end -- c0' c1' )
    { fixnum fixnum byte-array fixnum fixnum } declare
    2dup < [
        [
            [ swap nth-unsafe rot + tuck + ] 2keep
            1 +
        ] dip
        f16-ba-chunk
    ] [ 3drop ] if ;

: f32-ba-chunk ( c0 c1 data i end -- c0' c1' )
    { fixnum fixnum byte-array fixnum fixnum } declare
    2dup < [
        [
            [ alien-unsigned-2 rot + tuck + ] 2keep
            2 +
        ] dip
        f32-ba-chunk
    ] [ 3drop ] if ;

: f64-ba-loop ( c0 c1 data i end -- c0' c1' )
    { integer integer byte-array fixnum fixnum } declare
    2dup < [
        [
            [
                alien-unsigned-4 rot + 0xffffffff mod
                tuck + 0xffffffff mod
            ] 2keep
            4 +
        ] dip
        f64-ba-loop
    ] [ 3drop ] if ;

:: f16-ba ( c0 c1 data pos end -- c0' c1' )
    c0 c1 pos [ dup end < ] [
        dup 20 + end min :> chunk-end
        [ data ] dip chunk-end f16-ba-chunk
        [ [ 0xff bitand ] [ -8 shift ] bi + ] bi@
        chunk-end
    ] while drop
    [ 255 mod ] bi@ ;

:: f32-ba ( c0 c1 data pos end -- c0' c1' )
    c0 c1 pos [ dup end < ] [
        dup 240 + end min :> chunk-end
        [ data ] dip chunk-end f32-ba-chunk
        [ [ 0xffff bitand ] [ -16 shift ] bi + ] bi@
        chunk-end
    ] while drop
    [ 65535 mod ] bi@ ;

:: read-le-word ( bytes off n -- w )
    0 n <iota> [| j |
        off j + bytes nth j 8 * shift bitor
    ] each ; inline

:: fletcher-seq-loop ( c0 c1 data pos end wb m -- c0' c1' )
    c0 c1 pos [ dup end < ] [
        dup :> p
        [
            data p wb read-le-word
            rot + m mod
            tuck + m mod
        ] dip
        wb +
    ] while drop ;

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
        len pos - dup wb mod - pos + :> end
        end pos > [
            data byte-array? alien.data:little-endian? and [
                wb {
                    { 1 [ c0 c1 data pos end f16-ba ] }
                    { 2 [ c0 c1 data pos end f32-ba ] }
                    { 4 [ c0 c1 data pos end f64-ba-loop ] }
                } case
            ] [
                c0 c1 data pos end wb m fletcher-seq-loop
            ] if c1! c0!
            end pos!
        ] when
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
    state c0>>
    state c1>>
    state modulus>> :> m
    state bytes>> :> buf
    buf empty? [
        [ buf le> + m mod ] dip over + m mod
    ] unless
    state half-bits>> shift swap bitor ;

M: fletcher-16 checksum-bytes [ swap add-checksum-bytes get-checksum ] with-checksum-state ;
M: fletcher-32 checksum-bytes [ swap add-checksum-bytes get-checksum ] with-checksum-state ;
M: fletcher-64 checksum-bytes [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: fletcher-16 checksum-stream [ swap add-checksum-stream get-checksum ] with-checksum-state ;
M: fletcher-32 checksum-stream [ swap add-checksum-stream get-checksum ] with-checksum-state ;
M: fletcher-64 checksum-stream [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: fletcher-16 checksum
INSTANCE: fletcher-32 checksum
INSTANCE: fletcher-64 checksum
