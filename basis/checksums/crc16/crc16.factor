! Copyright (C) 2016 Alexander Ilin.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors checksums endian kernel literals locals math
math.bitwise sequences sequences.private specialized-arrays ;
FROM: alien.c-types => ushort ;
SPECIALIZED-ARRAY: ushort
IN: checksums.crc16

<<
CONSTANT: crc16-polynomial 0xa001

: reflect-16 ( n -- n' )
    0 16 [
        1 shift over 1 bitand bitor
        [ -1 shift ] dip
    ] times nip ;

: make-reflected-crc16-table ( poly -- table )
    reflect-16
    256 <iota> [
        8 [
            [ 2/ ] [ even? ] bi [ over bitxor ] unless
        ] times
    ] ushort-array{ } map-as nip ;

: make-normal-crc16-table ( poly -- table )
    256 <iota> [
        8 shift 8 [
            dup 0x8000 bitand 0 =
            [ 1 shift ] [ 1 shift over bitxor ] if
            0xffff bitand
        ] times
    ] ushort-array{ } map-as nip ;

TUPLE: crc16-params
    { table ushort-array read-only }
    { init fixnum read-only }
    { xorout fixnum read-only }
    { reflect-in? boolean read-only }
    { reflect-out? boolean read-only }
    { le? boolean read-only } ;

:: <crc16-params> ( poly init xorout reflect-in? reflect-out? -- params )
    poly reflect-in?
    [ make-reflected-crc16-table ] [ make-normal-crc16-table ] if
    init xorout reflect-in? reflect-out? f crc16-params boa ;
>>

CONSTANT: crc16-table $[ 0x8005 make-reflected-crc16-table ]

SINGLETON: crc16

CONSTANT: crc16-modbus $[
    0x8005 0xffff 0x0000 t t <crc16-params>
]

CONSTANT: crc16-arc $[
    0x8005 0x0000 0x0000 t t <crc16-params>
]

CONSTANT: crc16-ccitt-false $[
    0x1021 0xffff 0x0000 f f <crc16-params>
]

CONSTANT: crc16-xmodem $[
    0x1021 0x0000 0x0000 f f <crc16-params>
]

CONSTANT: crc16-kermit $[
    0x1021 0x0000 0x0000 t t <crc16-params>
]

CONSTANT: crc16-x25 $[
    0x1021 0xffff 0xffff t t <crc16-params>
]

CONSTANT: crc16-usb $[
    0x8005 0xffff 0xffff t t <crc16-params>
]

<PRIVATE

: (crc16-ref) ( crc ch table -- crc' )
    [ dupd bitxor 0xff bitand ] dip nth-unsafe
    swap -8 shift bitxor ; inline

: (crc16-norm) ( crc ch table -- crc' )
    [ [ dup -8 shift ] dip bitxor 0xff bitand ] dip nth-unsafe
    swap 8 shift 0xffff bitand bitxor ; inline

: update-crc16-ref ( crc bytes table -- crc' )
    '[ _ (crc16-ref) ] each ; inline

: update-crc16-norm ( crc bytes table -- crc' )
    '[ _ (crc16-norm) ] each ; inline

: finalize-crc16 ( crc params -- bytes )
    [
        dup [ reflect-in?>> ] [ reflect-out?>> ] bi xor
        [ [ reflect-16 ] dip ] when
        xorout>> bitxor
    ] [ le?>> ] bi
    [ 2 >le ] [ 2 >be ] if ; inline

TUPLE: crc16-state < checksum-state
    { crc fixnum }
    { params crc16-params } ;

CONSTANT: crc16-le-modbus $[
    0x8005 make-reflected-crc16-table 0xffff 0x0000 t t t crc16-params boa
]

PRIVATE>

: (crc16) ( crc ch -- crc )
    crc16-table (crc16-ref) ; inline

M: crc16-params initialize-checksum-state
    dup init>> swap crc16-state new-checksum-state
    swap >>params swap >>crc ;

M: crc16 initialize-checksum-state
    drop crc16-le-modbus initialize-checksum-state ;

M: crc16-state add-checksum-bytes
    over params>> dup reflect-in?>>
    [ table>> [ dup crc>> ] 2dip update-crc16-ref ]
    [ table>> [ dup crc>> ] 2dip update-crc16-norm ] if
    >>crc ;

M: crc16-state get-checksum
    [ crc>> ] [ params>> ] bi finalize-crc16 ;

M: crc16-params checksum-bytes
    [
        [ init>> ] [ table>> ] [ reflect-in?>> ] tri
        [ [ swap ] dip update-crc16-ref ]
        [ [ swap ] dip update-crc16-norm ] if
    ] keep finalize-crc16 ;

M: crc16-params checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

M: crc16 checksum-bytes
    drop crc16-le-modbus checksum-bytes ;

M: crc16 checksum-stream
    drop crc16-le-modbus checksum-stream ;

INSTANCE: crc16 checksum
INSTANCE: crc16-params checksum
