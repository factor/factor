! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types byte-arrays checksums kernel
locals math math.bitwise math.order sequences sequences.private
specialized-arrays ;
SPECIALIZED-ARRAY: ulong
IN: checksums.siphash

<PRIVATE

: rotl64 ( x n -- y )
    [ shift 64 bits ] [ 64 - shift ] 2bi bitor ; inline

:: read-u64-le ( buf offset -- n )
    offset     buf nth-unsafe
    offset 1 + buf nth-unsafe 8 shift bitor
    offset 2 + buf nth-unsafe 16 shift bitor
    offset 3 + buf nth-unsafe 24 shift bitor
    offset 4 + buf nth-unsafe 32 shift bitor
    offset 5 + buf nth-unsafe 40 shift bitor
    offset 6 + buf nth-unsafe 48 shift bitor
    offset 7 + buf nth-unsafe 56 shift bitor ; inline

:: sipround ( v -- )
    0 v nth-unsafe 1 v nth-unsafe + 64 bits :> v0a
    1 v nth-unsafe 13 rotl64 v0a bitxor :> v1a
    v0a 32 rotl64 :> v0b
    2 v nth-unsafe 3 v nth-unsafe + 64 bits :> v2a
    3 v nth-unsafe 16 rotl64 v2a bitxor :> v3a
    v0b v3a + 64 bits :> v0c
    v3a 21 rotl64 v0c bitxor :> v3b
    v2a v1a + 64 bits :> v2b
    v1a 17 rotl64 v2b bitxor :> v1b
    v2b 32 rotl64 :> v2c
    v0c 0 v set-nth-unsafe
    v1b 1 v set-nth-unsafe
    v2c 2 v set-nth-unsafe
    v3b 3 v set-nth-unsafe ; inline

:: sip-compress-word ( v m c -- )
    3 v nth-unsafe m bitxor 3 v set-nth-unsafe
    c [ v sipround ] times
    0 v nth-unsafe m bitxor 0 v set-nth-unsafe ; inline

TUPLE: siphash-state < checksum-state
    { v ulong-array }
    { buf byte-array }
    { buflen fixnum }
    { total integer }
    { c fixnum }
    { d fixnum } ;

:: <siphash-state> ( key c d -- state )
    key 0 read-u64-le :> k0
    key 8 read-u64-le :> k1
    4 <ulong-array> :> v
    0x736f6d6570736575 k0 bitxor 0 v set-nth-unsafe
    0x646f72616e646f6d k1 bitxor 1 v set-nth-unsafe
    0x6c7967656e657261 k0 bitxor 2 v set-nth-unsafe
    0x7465646279746573 k1 bitxor 3 v set-nth-unsafe
    siphash-state new-checksum-state
    v >>v
    8 <byte-array> >>buf
    0 >>buflen
    0 >>total
    c >>c
    d >>d ;

:: siphash-update ( state data -- state )
    data length :> len
    len 0 > [
        state v>> :> v
        state buf>> :> buf
        state c>> :> c
        state total>> len + state total<<
        0 [ dup len < ] [
            dup :> off
            state buflen>> :> bpos
            bpos 0 = len off - 8 >= and [
                data byte-array? [
                    v data off read-u64-le c sip-compress-word
                ] [
                    8 <iota> [| k |
                        off k + data nth k buf set-nth-unsafe
                    ] each
                    v buf 0 read-u64-le c sip-compress-word
                ] if
                8 +
            ] [
                8 bpos - len off - min :> take
                take <iota> [| k |
                    off k + data nth bpos k + buf set-nth-unsafe
                ] each
                bpos take + :> newlen
                newlen 8 = [
                    v buf 0 read-u64-le c sip-compress-word
                    0 state buflen<<
                ] [
                    newlen state buflen<<
                ] if
                take +
            ] if
        ] while drop
    ] when
    state ;

:: siphash-finalize ( state -- value )
    state v>> clone :> v
    state buf>> :> buf
    state buflen>> :> blen
    state total>> 0xff bitand 56 shift
    blen <iota> [| k |
        k buf nth-unsafe k 3 shift shift bitor
    ] each :> b
    v b state c>> sip-compress-word
    2 v nth-unsafe 0xff bitxor 2 v set-nth-unsafe
    state d>> [ v sipround ] times
    0 v nth-unsafe 1 v nth-unsafe bitxor
    2 v nth-unsafe bitxor 3 v nth-unsafe bitxor ;

PRIVATE>

TUPLE: siphash
    { key byte-array read-only }
    { c fixnum read-only }
    { d fixnum read-only } ;

: <siphash> ( key c d -- siphash )
    [ >byte-array dup length 16 = [ "SipHash key must be 16 bytes" throw ] unless ] 2dip
    siphash boa ;

: <siphash-2-4> ( key -- siphash )
    2 4 <siphash> ;

: <siphash-1-3> ( key -- siphash )
    1 3 <siphash> ;

M: siphash-state clone
    call-next-method
    [ clone ] change-v
    [ clone ] change-buf ;

M: siphash initialize-checksum-state
    [ key>> ] [ c>> ] [ d>> ] tri <siphash-state> ;

M: siphash-state add-checksum-bytes
    siphash-update ;

M: siphash-state get-checksum
    siphash-finalize ;

M: siphash checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: siphash checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: siphash checksum
