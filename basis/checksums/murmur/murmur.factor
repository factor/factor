! Copyright (C) 2013 John Benediktsson.
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types alien.data byte-arrays checksums
endian grouping kernel math math.bitwise sequences
specialized-arrays ;
SPECIALIZED-ARRAY: uint

IN: checksums.murmur

TUPLE: murmur3-32 seed ;

C: <murmur3-32> murmur3-32

<PRIVATE

CONSTANT: c1 0xcc9e2d51
CONSTANT: c2 0x1b873593
CONSTANT: r1 15
CONSTANT: r2 13
CONSTANT: m 5
CONSTANT: n 0xe6546b64

: (hash-chunk) ( k -- k' )
    c1 w* r1 bitroll-32 c2 w* ; inline

: hash-chunk ( hash k -- hash' )
    (hash-chunk) bitxor r2 bitroll-32 m w* n w+ ; inline

: main-loop ( seq hash -- seq hash' )
    over dup length 4 mod head-slice*
    pick byte-array? alien.data:little-endian? and [
        uint cast-array swap [ hash-chunk ] reduce
    ] [
        4 <groups> swap [ le> hash-chunk ] reduce
    ] if ; inline

: end-case ( seq hash -- hash' )
    swap dup length
    [ 4 mod tail-slice* [ le> (hash-chunk) bitxor ] unless-empty ]
    [ bitxor ] bi 32 bits ; inline

: avalanche ( hash -- hash' )
    [ -16 shift ] [ bitxor 0x85ebca6b w* ] bi
    [ -13 shift ] [ bitxor 0xc2b2ae35 w* ] bi
    [ -16 shift ] [ bitxor ] bi ; inline

PRIVATE>

M: murmur3-32 checksum-bytes
    seed>> 32 bits main-loop end-case avalanche ;

INSTANCE: murmur3-32 checksum
