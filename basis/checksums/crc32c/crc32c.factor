! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types arrays byte-arrays checksums
combinators endian kernel literals locals math ranges sequences
sequences.private specialized-arrays ;
SPECIALIZED-ARRAY: uint
IN: checksums.crc32c

<<
CONSTANT: crc32c-polynomial 0x82f63b78

: make-crc32c-table-0 ( -- table )
    256 <iota> [
        8 [
            [ -1 shift ] [ even? ] bi [ crc32c-polynomial bitxor ] unless
        ] times
    ] uint-array{ } map-as ;

:: next-crc32c-table ( prev t0 -- next )
    prev [
        dup 0xff bitand t0 nth-unsafe
        swap -8 shift bitxor
    ] uint-array{ } map-as ;

:: make-crc32c-tables ( -- tables )
    make-crc32c-table-0 :> t0
    t0 t0 next-crc32c-table :> t1
    t1 t0 next-crc32c-table :> t2
    t2 t0 next-crc32c-table :> t3
    t0 t1 t2 t3 4array ;
>>

CONSTANT: crc32c-tables $[ make-crc32c-tables ]
CONSTANT: crc32c-table $[ make-crc32c-tables first ]

SINGLETON: crc32c

<PRIVATE

: (crc32c-byte) ( crc byte -- crc' )
    dupd bitxor 0xff bitand crc32c-table nth-unsafe
    swap -8 shift bitxor ; inline

:: update-crc32c-bytes ( crc data -- crc' )
    crc32c-tables :> tables
    0 tables nth-unsafe :> t0
    1 tables nth-unsafe :> t1
    2 tables nth-unsafe :> t2
    3 tables nth-unsafe :> t3
    data length :> len
    data byte-array? len 4 >= and [
        crc
        len -2 shift <iota> [| q |
            q 2 shift :> i
            i data nth-unsafe
            i 1 + data nth-unsafe 8 shift bitor
            i 2 + data nth-unsafe 16 shift bitor
            i 3 + data nth-unsafe 24 shift bitor
            bitxor
            {
                [ 0xff bitand t3 nth-unsafe ]
                [ -8 shift 0xff bitand t2 nth-unsafe ]
                [ -16 shift 0xff bitand t1 nth-unsafe ]
                [ -24 shift 0xff bitand t0 nth-unsafe ]
            } cleave
            bitxor bitxor bitxor
        ] each
        len -2 shift 2 shift len [a..b) [| i |
            i data nth-unsafe (crc32c-byte)
        ] each
    ] [
        crc data [ (crc32c-byte) ] each
    ] if ;

TUPLE: crc32c-state < checksum-state
    { crc integer } ;

PRIVATE>

M: crc32c initialize-checksum-state
    drop crc32c-state new-checksum-state
    0xffffffff >>crc ;

M: crc32c-state add-checksum-bytes
    [ update-crc32c-bytes ] curry change-crc ;

M: crc32c-state get-checksum
    crc>> 0xffffffff bitxor 4 >be ;

M: crc32c checksum-bytes
    drop 0xffffffff swap update-crc32c-bytes
    0xffffffff bitxor 4 >be ;

M: crc32c checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: crc32c checksum
