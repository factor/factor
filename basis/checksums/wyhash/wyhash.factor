! Copyright (C) 2021 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types alien.data byte-arrays checksums
endian grouping kernel locals math math.bitwise sequences
sequences.generalizations sequences.private specialized-arrays ;
SPECIALIZED-ARRAY: uint64_t
IN: checksums.wyhash

<PRIVATE

: wymum ( a b -- lo hi )
    [ 64 bits ] bi@ * [ 64 bits ] [ -64 shift ] bi ; inline

: wymix ( a b -- c )
    wymum bitxor ; inline

CONSTANT: P0 0xa0761d6478bd642f
CONSTANT: P1 0xe7037ed1a0b428db
CONSTANT: P2 0x8ebc6af09c88c6e3
CONSTANT: P3 0x589965cc75374cc3

:: wyr4 ( bytes offset -- n )
    offset     bytes nth
    offset 1 + bytes nth 8 shift bitor
    offset 2 + bytes nth 16 shift bitor
    offset 3 + bytes nth 24 shift bitor ; inline

:: wyr8 ( bytes offset -- n )
    offset     bytes nth
    offset 1 + bytes nth 8 shift bitor
    offset 2 + bytes nth 16 shift bitor
    offset 3 + bytes nth 24 shift bitor
    offset 4 + bytes nth 32 shift bitor
    offset 5 + bytes nth 40 shift bitor
    offset 6 + bytes nth 48 shift bitor
    offset 7 + bytes nth 56 shift bitor ; inline

:: native-mapper ( from to bytes c-type -- seq )
    from to bytes <slice>
    bytes byte-array? alien.data:little-endian? and
    [ c-type cast-array ]
    [ c-type heap-size <groups> [ le> ] map ] if ; inline

:: wyhash-small ( bytes len -- a b )
    len 0 > [
        0 bytes nth 16 shift
        len -1 shift bytes nth 8 shift bitor
        len 1 - bytes nth bitor
        0
    ] [
        0 0
    ] if ; inline

:: wyhash-short-final2 ( bytes len -- a b )
    len 8 <= [
        len 4 >= [
            bytes 0 wyr4
            bytes len 4 - wyr4
        ] [
            bytes len wyhash-small
        ] if
    ] [
        bytes 0 wyr8
        bytes len 8 - wyr8
    ] if ; inline

:: wyhash-short-final34 ( bytes len -- a b )
    len 4 >= [
        len -3 shift 2 shift :> shift4
        bytes 0 wyr4 32 shift bytes shift4 wyr4 bitor
        bytes len 4 - wyr4 32 shift bytes len 4 - shift4 - wyr4 bitor
    ] [
        bytes len wyhash-small
    ] if ; inline

:: wyhash-long ( bytes len seed! -- a b seed' )
    len 1 - dup 48 mod - :> len/48
    len 1 - dup 16 mod - :> len/16

    len/48 0 > [
        seed :> see1!
        seed :> see2!
        0 len/48 bytes uint64_t native-mapper 6 <groups> [
            6 firstn-unsafe :> ( n0 n1 n2 n3 n4 n5 )
            n0 P1 bitxor n1 seed bitxor wymix seed!
            n2 P2 bitxor n3 see1 bitxor wymix see1!
            n4 P3 bitxor n5 see2 bitxor wymix see2!
        ] each
        see1 see2 bitxor seed bitxor seed!
    ] when

    len/16 len/48 > [
        len/48 len/16 bytes uint64_t native-mapper 2 <groups> [
            first2-unsafe :> ( n0 n1 )
            n0 P1 bitxor n1 seed bitxor wymix seed!
        ] each
    ] when

    len 16 - len bytes uint64_t native-mapper first2
    seed ; inline

:: wyhash-finish-final23 ( a b seed len -- value )
    len P1 bitxor a P1 bitxor b seed bitxor wymix wymix ; inline

:: wyhash-finish-final4 ( a b seed len -- value )
    a P1 bitxor b seed bitxor wymum
    [ P0 bitxor len bitxor ] [ P1 bitxor ] bi* wymix ; inline

PRIVATE>

TUPLE: wyhash-final2 seed ;
TUPLE: wyhash-final3 seed ;
TUPLE: wyhash-final4 seed ;
TUPLE: wyhash < wyhash-final4 ;

C: <wyhash-final2> wyhash-final2
C: <wyhash-final3> wyhash-final3
C: <wyhash-final4> wyhash-final4
C: <wyhash> wyhash

M:: wyhash-final2 checksum-bytes ( bytes checksum -- value )
    checksum seed>> 64 bits P0 bitxor :> seed
    bytes length :> len
    len 16 <= [
        bytes len wyhash-short-final2 seed
    ] [
        bytes len seed wyhash-long
    ] if
    len wyhash-finish-final23 ;

M:: wyhash-final3 checksum-bytes ( bytes checksum -- value )
    checksum seed>> 64 bits P0 bitxor :> seed
    bytes length :> len
    len 16 <= [
        bytes len wyhash-short-final34 seed
    ] [
        bytes len seed wyhash-long
    ] if
    len wyhash-finish-final23 ;

M:: wyhash-final4 checksum-bytes ( bytes checksum -- value )
    checksum seed>> 64 bits dup P0 bitxor P1 wymix bitxor :> seed
    bytes length :> len
    len 16 <= [
        bytes len wyhash-short-final34 seed
    ] [
        bytes len seed wyhash-long
    ] if
    len wyhash-finish-final4 ;

INSTANCE: wyhash-final2 checksum
INSTANCE: wyhash-final3 checksum
INSTANCE: wyhash-final4 checksum
