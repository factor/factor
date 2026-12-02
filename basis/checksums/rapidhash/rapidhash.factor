! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types alien.data byte-arrays checksums
endian grouping kernel locals math math.bitwise sequences
sequences.generalizations sequences.private specialized-arrays ;
SPECIALIZED-ARRAY: uint64_t
IN: checksums.rapidhash

<PRIVATE

CONSTANT: S0 0x2d358dccaa6c78a5
CONSTANT: S1 0x8bb84b93962eacc9
CONSTANT: S2 0x4b33a62ed433d4a3
CONSTANT: S3 0x4d5a2da51de1aa47
CONSTANT: S4 0xa0761d6478bd642f
CONSTANT: S5 0xe7037ed1a0b428db
CONSTANT: S6 0x90ed1765281c388c
CONSTANT: S7 0xaaaaaaaaaaaaaaaa

: rapid-mum ( a b -- lo hi )
    [ 64 bits ] bi@ * [ 64 bits ] [ -64 shift ] bi ; inline

: rapid-mix ( a b -- c )
    rapid-mum bitxor ; inline

:: r32 ( bytes offset -- n )
    offset     bytes nth
    offset 1 + bytes nth 8 shift bitor
    offset 2 + bytes nth 16 shift bitor
    offset 3 + bytes nth 24 shift bitor ; inline

:: r64 ( bytes offset -- n )
    offset     bytes nth
    offset 1 + bytes nth 8 shift bitor
    offset 2 + bytes nth 16 shift bitor
    offset 3 + bytes nth 24 shift bitor
    offset 4 + bytes nth 32 shift bitor
    offset 5 + bytes nth 40 shift bitor
    offset 6 + bytes nth 48 shift bitor
    offset 7 + bytes nth 56 shift bitor ; inline

:: native-u64 ( from to bytes -- seq )
    from to bytes <slice>
    bytes byte-array? alien.data:little-endian? and
    [ uint64_t cast-array ]
    [ 8 <groups> [ le> ] map ] if ; inline

:: rapidhash-short ( bytes len seed -- a b seed' )
    len 4 >= [
        seed len bitxor :> seed'
        len 8 >= [
            bytes 0 r64
            bytes len 8 - r64
        ] [
            bytes 0 r32
            bytes len 4 - r32
        ] if
        seed'
    ] [
        len 0 > [
            0 bytes nth 45 shift len 1 - bytes nth bitor
            len -1 shift bytes nth
            seed
        ] [
            0 0 seed
        ] if
    ] if ; inline

:: rapidhash-long ( bytes len seed! -- a b seed' i )
    len 1 - dup 112 mod - :> len/112
    len len/112 - :> i
    len/112 :> p

    len/112 0 > [
        seed :> see1!
        seed :> see2!
        seed :> see3!
        seed :> see4!
        seed :> see5!
        seed :> see6!
        0 len/112 bytes native-u64 14 <groups> [
            14 firstn-unsafe :> ( n0 n1 n2 n3 n4 n5 n6 n7 n8 n9 n10 n11 n12 n13 )
            n0  S0 bitxor n1  seed bitxor rapid-mix seed!
            n2  S1 bitxor n3  see1 bitxor rapid-mix see1!
            n4  S2 bitxor n5  see2 bitxor rapid-mix see2!
            n6  S3 bitxor n7  see3 bitxor rapid-mix see3!
            n8  S4 bitxor n9  see4 bitxor rapid-mix see4!
            n10 S5 bitxor n11 see5 bitxor rapid-mix see5!
            n12 S6 bitxor n13 see6 bitxor rapid-mix see6!
        ] each
        seed see1 bitxor see2 see3 bitxor bitxor
        see4 see5 bitxor see6 bitxor bitxor seed!
    ] when

    i 16 > [
        bytes p r64 S2 bitxor bytes p 8 + r64 seed bitxor rapid-mix seed!
        i 32 > [
            bytes p 16 + r64 S2 bitxor bytes p 24 + r64 seed bitxor rapid-mix seed!
            i 48 > [
                bytes p 32 + r64 S1 bitxor bytes p 40 + r64 seed bitxor rapid-mix seed!
                i 64 > [
                    bytes p 48 + r64 S1 bitxor bytes p 56 + r64 seed bitxor rapid-mix seed!
                    i 80 > [
                        bytes p 64 + r64 S2 bitxor bytes p 72 + r64 seed bitxor rapid-mix seed!
                        i 96 > [
                            bytes p 80 + r64 S1 bitxor bytes p 88 + r64 seed bitxor rapid-mix seed!
                        ] when
                    ] when
                ] when
            ] when
        ] when
    ] when

    bytes len 16 - r64 i bitxor
    bytes len 8 - r64
    seed i ; inline

PRIVATE>

TUPLE: rapidhash seed ;

C: <rapidhash> rapidhash

M:: rapidhash checksum-bytes ( bytes checksum -- value )
    checksum seed>> 64 bits dup S2 bitxor S1 rapid-mix bitxor :> seed
    bytes length :> len
    len 16 <= [
        bytes len seed rapidhash-short len
    ] [
        bytes len seed rapidhash-long
    ] if :> ( a b seed' i )
    a S1 bitxor b seed' bitxor rapid-mum
    [ S7 bitxor ] [ S1 bitxor i bitxor ] bi* rapid-mix ;

INSTANCE: rapidhash checksum
