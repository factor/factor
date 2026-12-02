! Copyright (C) 2013 John Benediktsson.
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types alien.data byte-arrays checksums
combinators endian grouping kernel math math.bitwise sequences
specialized-arrays ;
SPECIALIZED-ARRAY: uint

IN: checksums.superfast

TUPLE: superfast seed ;
C: <superfast> superfast

<PRIVATE

: (main-loop) ( hash n -- hash' )
    [ 16 bits ] [ -16 shift ] bi
    [ + ] [ 11 shift dupd bitxor ] bi*
    [ 16 shift ] [ bitxor ] bi* 32 bits
    [ -11 shift ] [ w+ ] bi ; inline

: main-loop ( seq hash -- seq hash' )
    over dup length 4 mod head-slice*
    pick byte-array? alien.data:little-endian? and [
        uint cast-array swap [ (main-loop) ] reduce
    ] [
        4 <groups> swap [ le> (main-loop) ] reduce
    ] if ; inline

: end-case ( seq hash -- hash' )
    swap dup length 4 mod [ tail-slice* ] keep {
        { 0 [ drop ] }
        { 1 [
            first 8 >signed w+ [ 10 shift ] [ bitxor ] bi 32 bits
            [ -1 shift ] [ w+ ] bi
        ] }
        { 2 [
            le> w+ [ 11 shift ] [ bitxor ] bi 32 bits
            [ -17 shift ] [ w+ ] bi
        ] }
        { 3 [
            unclip-last-slice
            [ le> w+ [ 16 shift ] [ bitxor ] bi ]
            [ 8 >signed 18 shift bitxor ] bi* 32 bits
            [ -11 shift ] [ w+ ] bi
        ] }
    } case ; inline

: avalanche ( hash -- hash' )
    [ 3 shift ] [ bitxor ] bi 32 bits [ -5 shift ] [ w+ ] bi
    [ 4 shift ] [ bitxor ] bi 32 bits [ -17 shift ] [ w+ ] bi
    [ 25 shift ] [ bitxor ] bi 32 bits [ -6 shift ] [ w+ ] bi ; inline

PRIVATE>

M: superfast checksum-bytes
    seed>> 32 bits main-loop end-case avalanche ;

INSTANCE: superfast checksum
