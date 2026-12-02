! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.accessors alien.c-types alien.data arrays
byte-arrays checksums endian kernel kernel.private literals
locals math ranges sequences sequences.private specialized-arrays ;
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

CONSTANT: crc32c-t0 $[ make-crc32c-tables 0 swap nth ]
CONSTANT: crc32c-t1 $[ make-crc32c-tables 1 swap nth ]
CONSTANT: crc32c-t2 $[ make-crc32c-tables 2 swap nth ]
CONSTANT: crc32c-t3 $[ make-crc32c-tables 3 swap nth ]

: (crc32c-byte) ( crc byte -- crc' )
    { fixnum fixnum } declare
    dupd bitxor 0xff bitand crc32c-t0 nth-unsafe
    swap -8 shift bitxor ; inline

: crc32c-slice4-step ( crc word -- crc' )
    { fixnum fixnum } declare
    bitxor
    dup 0xff bitand crc32c-t3 nth-unsafe
    over -8 shift 0xff bitand crc32c-t2 nth-unsafe bitxor
    over -16 shift 0xff bitand crc32c-t1 nth-unsafe bitxor
    swap -24 shift 0xff bitand crc32c-t0 nth-unsafe bitxor ; inline

: crc32c-ba-loop ( crc data i end -- crc' )
    { fixnum byte-array fixnum fixnum } declare
    2dup < [
        [ [ alien-unsigned-4 crc32c-slice4-step ] 2keep 4 + ] dip
        crc32c-ba-loop
    ] [ 3drop ] if ;

: crc32c-ba-tail ( crc data i end -- crc' )
    { fixnum byte-array fixnum fixnum } declare
    2dup < [
        [ [ swap nth-unsafe (crc32c-byte) ] 2keep 1 + ] dip
        crc32c-ba-tail
    ] [ 3drop ] if ;

:: update-crc32c-ba ( crc data -- crc' )
    data length :> len
    len -2 shift 2 shift :> len4
    crc data 0 len4 crc32c-ba-loop
    data len4 len crc32c-ba-tail ; inline

: update-crc32c-bytes ( crc data -- crc' )
    dup byte-array? alien.data:little-endian? and [
        update-crc32c-ba
    ] [
        [ (crc32c-byte) ] each
    ] if ;

TUPLE: crc32c-state < checksum-state
    { crc fixnum } ;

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
