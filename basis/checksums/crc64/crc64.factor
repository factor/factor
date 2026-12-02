! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types checksums endian kernel literals
locals math math.bitwise sequences sequences.private
specialized-arrays ;
SPECIALIZED-ARRAY: ulong
IN: checksums.crc64

<<
: reflect-64 ( n -- n' )
    0 64 [
        1 shift over 1 bitand bitor
        [ -1 shift ] dip
    ] times nip ;

: make-reflected-crc64-table ( poly -- table )
    reflect-64
    256 <iota> [
        8 [
            [ -1 shift ] [ even? ] bi [ over bitxor ] unless
        ] times
    ] ulong-array{ } map-as nip ;

: make-normal-crc64-table ( poly -- table )
    256 <iota> [
        56 shift 8 [
            dup 0x8000000000000000 bitand zero?
            [ 1 shift ] [ 1 shift over bitxor ] if
            64 bits
        ] times
    ] ulong-array{ } map-as nip ;

TUPLE: crc64-params
    { table ulong-array read-only }
    { init integer read-only }
    { xorout integer read-only }
    { reflect-in? boolean read-only }
    { reflect-out? boolean read-only } ;

:: <crc64-params> ( poly init xorout reflect-in? reflect-out? -- params )
    poly reflect-in?
    [ make-reflected-crc64-table ] [ make-normal-crc64-table ] if
    init xorout reflect-in? reflect-out? crc64-params boa ;
>>

CONSTANT: crc64-ecma $[
    0x42f0e1eba9ea3693 0 0 f f <crc64-params>
]

CONSTANT: crc64-xz $[
    0x42f0e1eba9ea3693 0xffffffffffffffff 0xffffffffffffffff t t <crc64-params>
]

CONSTANT: crc64-nvme $[
    0xad93d23594c93659 0xffffffffffffffff 0xffffffffffffffff t t <crc64-params>
]

CONSTANT: crc64-iso $[
    0x000000000000001b 0xffffffffffffffff 0xffffffffffffffff t t <crc64-params>
]

<PRIVATE

: (crc64-ref) ( crc ch table -- crc' )
    [ dupd bitxor 0xff bitand ] dip nth-unsafe
    swap -8 shift bitxor ; inline

: (crc64-norm) ( crc ch table -- crc' )
    [ [ dup -56 shift ] dip bitxor 0xff bitand ] dip nth-unsafe
    swap 8 shift 64 bits bitxor ; inline

: update-crc64-ref ( crc bytes table -- crc' )
    '[ _ (crc64-ref) ] each ; inline

: update-crc64-norm ( crc bytes table -- crc' )
    '[ _ (crc64-norm) ] each ; inline

: finalize-crc64 ( crc params -- bytes )
    dup [ reflect-in?>> ] [ reflect-out?>> ] bi xor
    [ [ reflect-64 ] dip ] when
    xorout>> bitxor 8 >be ; inline

TUPLE: crc64-state < checksum-state
    { crc integer }
    { params crc64-params } ;

PRIVATE>

M: crc64-params initialize-checksum-state
    dup init>> swap crc64-state new-checksum-state
    swap >>params swap >>crc ;

M: crc64-state add-checksum-bytes
    over params>> dup reflect-in?>>
    [ table>> [ dup crc>> ] 2dip update-crc64-ref ]
    [ table>> [ dup crc>> ] 2dip update-crc64-norm ] if
    >>crc ;

M: crc64-state get-checksum
    [ crc>> ] [ params>> ] bi finalize-crc64 ;

M: crc64-params checksum-bytes
    [
        [ init>> ] [ table>> ] [ reflect-in?>> ] tri
        [ [ swap ] dip update-crc64-ref ]
        [ [ swap ] dip update-crc64-norm ] if
    ] keep finalize-crc64 ;

M: crc64-params checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: crc64-params checksum
