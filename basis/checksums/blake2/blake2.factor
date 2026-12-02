! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.accessors alien.c-types alien.data
byte-arrays checksums kernel kernel.private locals math
math.bitwise math.order sequences sequences.private
specialized-arrays typed ;
SPECIALIZED-ARRAY: uint
SPECIALIZED-ARRAY: ulong
IN: checksums.blake2

<PRIVATE

CONSTANT: blake2b-iv ulong-array{
    0x6a09e667f3bcc908 0xbb67ae8584caa73b
    0x3c6ef372fe94f82b 0xa54ff53a5f1d36f1
    0x510e527fade682d1 0x9b05688c2b3e6c1f
    0x1f83d9abfb41bd6b 0x5be0cd19137e2179
}

CONSTANT: blake2s-iv uint-array{
    0x6a09e667 0xbb67ae85 0x3c6ef372 0xa54ff53a
    0x510e527f 0x9b05688c 0x1f83d9ab 0x5be0cd19
}

CONSTANT: blake2-sigma {
    {  0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15 }
    { 14 10  4  8  9 15 13  6  1 12  0  2 11  7  5  3 }
    { 11  8 12  0  5  2 15 13 10 14  3  6  7  1  9  4 }
    {  7  9  3  1 13 12 11 14  2  6  5 10  4  0 15  8 }
    {  9  0  5  7  2  4 10 15 14  1 11 12  6  8  3 13 }
    {  2 12  6 10  0 11  8  3  4 13  7  5 15 14  1  9 }
    { 12  5  1 15 14 13  4 10  0  7  6  3  9  2  8 11 }
    { 13 11  7 14 12  1  3  9  5  0 15  4  8  6  2 10 }
    {  6 15 14  9 11  3  0  8 12  2 13  7  1  4 10  5 }
    { 10  2  8  4  7  6  1  5 15 11  9 14  3 12 13  0 }
}

: rotr64 ( x n -- y )
    [ neg shift ] [ 64 swap - shift 64 bits ] 2bi bitor ; inline

: rotr32 ( x n -- y )
    { fixnum fixnum } declare
    [ neg shift ] [ 32 swap - shift 32 bits ] 2bi bitor ; inline

: b2s-add3 ( a b c -- d )
    { fixnum fixnum fixnum } declare + + 32 bits ; inline

: b2s-add2 ( a b -- c )
    { fixnum fixnum } declare + 32 bits ; inline

: b2s-xor-rotr ( a b n -- c )
    { fixnum fixnum fixnum } declare [ bitxor ] dip rotr32 ; inline

: read-u32-le ( buf offset -- n )
    { byte-array fixnum } declare
    alien.data:little-endian? [
        alien-unsigned-4
    ] [
        over over nth-unsafe
        pick pick 1 + swap nth-unsafe 8 shift bitor
        pick pick 2 + swap nth-unsafe 16 shift bitor
        -rot 3 + swap nth-unsafe 24 shift bitor
    ] if ; inline

: read-u64-le ( buf offset -- n )
    { byte-array fixnum } declare
    alien.data:little-endian? [
        alien-unsigned-8
    ] [
        [ read-u32-le ] [ 4 + read-u32-le 32 shift ] 2bi bitor
    ] if ; inline

! ======================== BLAKE2b ========================

:: blake2b-g ( v a b c d x y -- )
    a v nth-unsafe b v nth-unsafe + x + 64 bits a v set-nth-unsafe
    d v nth-unsafe a v nth-unsafe bitxor 32 rotr64 d v set-nth-unsafe
    c v nth-unsafe d v nth-unsafe + 64 bits c v set-nth-unsafe
    b v nth-unsafe c v nth-unsafe bitxor 24 rotr64 b v set-nth-unsafe
    a v nth-unsafe b v nth-unsafe + y + 64 bits a v set-nth-unsafe
    d v nth-unsafe a v nth-unsafe bitxor 16 rotr64 d v set-nth-unsafe
    c v nth-unsafe d v nth-unsafe + 64 bits c v set-nth-unsafe
    b v nth-unsafe c v nth-unsafe bitxor 63 rotr64 b v set-nth-unsafe ; inline

:: blake2b-compress ( h v m buf t last? -- )
    16 <iota> [| i |
        buf i 3 shift read-u64-le i m set-nth-unsafe
    ] each
    8 <iota> [| i |
        i h nth-unsafe i v set-nth-unsafe
        i blake2b-iv nth-unsafe i 8 + v set-nth-unsafe
    ] each
    12 v nth-unsafe t 64 bits bitxor 12 v set-nth-unsafe
    13 v nth-unsafe t -64 shift 64 bits bitxor 13 v set-nth-unsafe
    last? [
        14 v nth-unsafe 0xffffffffffffffff bitxor 14 v set-nth-unsafe
    ] when
    12 <iota> [| r |
        r 10 mod blake2-sigma nth-unsafe :> s
        v 0 4  8 12  0 s nth-unsafe m nth-unsafe  1 s nth-unsafe m nth-unsafe blake2b-g
        v 1 5  9 13  2 s nth-unsafe m nth-unsafe  3 s nth-unsafe m nth-unsafe blake2b-g
        v 2 6 10 14  4 s nth-unsafe m nth-unsafe  5 s nth-unsafe m nth-unsafe blake2b-g
        v 3 7 11 15  6 s nth-unsafe m nth-unsafe  7 s nth-unsafe m nth-unsafe blake2b-g
        v 0 5 10 15  8 s nth-unsafe m nth-unsafe  9 s nth-unsafe m nth-unsafe blake2b-g
        v 1 6 11 12 10 s nth-unsafe m nth-unsafe 11 s nth-unsafe m nth-unsafe blake2b-g
        v 2 7  8 13 12 s nth-unsafe m nth-unsafe 13 s nth-unsafe m nth-unsafe blake2b-g
        v 3 4  9 14 14 s nth-unsafe m nth-unsafe 15 s nth-unsafe m nth-unsafe blake2b-g
    ] each
    8 <iota> [| i |
        i h nth-unsafe i v nth-unsafe bitxor i 8 + v nth-unsafe bitxor
        i h set-nth-unsafe
    ] each ;

TUPLE: blake2b-state < checksum-state
    { h ulong-array }
    { v ulong-array }
    { m ulong-array }
    { buf byte-array }
    { buflen fixnum }
    { total integer }
    { digest-length fixnum }
    { block-size fixnum } ;

:: <blake2b-state> ( digest-length key -- state )
    digest-length 1 64 between? [ "BLAKE2b digest length must be 1..64" throw ] unless
    key length :> keylen
    keylen 0 64 between? [ "BLAKE2b key length must be 0..64" throw ] unless
    blake2b-iv clone :> h
    0 h nth-unsafe 0x01010000 keylen 8 shift bitor digest-length bitor bitxor
    0 h set-nth-unsafe
    128 <byte-array> :> buf
    keylen 0 > [
        keylen <iota> [| i | i key nth i buf set-nth-unsafe ] each
    ] when
    blake2b-state new-checksum-state
    h >>h
    16 <ulong-array> >>v
    16 <ulong-array> >>m
    buf >>buf
    keylen 0 > 128 0 ? >>buflen
    0 >>total
    digest-length >>digest-length
    128 >>block-size ;

:: blake2b-update ( state data -- state )
    data length :> len
    len 0 > [
        state h>> :> h
        state v>> :> v
        state m>> :> m
        state buf>> :> buf
        0 [ dup len < ] [
            dup :> off
            state buflen>> 128 = [
                state total>> 128 + dup state total<<
                [ h v m buf ] dip f blake2b-compress
                0 state buflen<<
            ] when
            128 state buflen>> - len off - min :> take
            state buflen>> :> bpos
            take <iota> [| k |
                off k + data nth bpos k + buf set-nth-unsafe
            ] each
            bpos take + state buflen<<
            take +
        ] while drop
    ] when
    state ;

:: blake2b-finalize ( state -- bytes )
    state h>> clone :> h
    16 <ulong-array> :> v
    16 <ulong-array> :> m
    128 <byte-array> :> buf
    state buflen>> :> blen
    blen <iota> [| i |
        i state buf>> nth-unsafe i buf set-nth-unsafe
    ] each
    h v m buf state total>> blen + t blake2b-compress
    state digest-length>> :> outlen
    outlen <byte-array> :> out
    outlen <iota> [| i |
        i -3 shift h nth-unsafe
        i 7 bitand 3 shift neg shift
        0xff bitand
        i out set-nth-unsafe
    ] each
    out ;

! ======================== BLAKE2s ========================

:: blake2s-g ( v a b c d x y -- )
    a v nth-unsafe b v nth-unsafe x b2s-add3 :> a1
    d v nth-unsafe a1 16 b2s-xor-rotr :> d1
    c v nth-unsafe d1 b2s-add2 :> c1
    b v nth-unsafe c1 12 b2s-xor-rotr :> b1
    a1 b1 y b2s-add3 :> a2
    d1 a2 8 b2s-xor-rotr :> d2
    c1 d2 b2s-add2 :> c2
    b1 c2 7 b2s-xor-rotr :> b2
    a2 a v set-nth-unsafe
    b2 b v set-nth-unsafe
    c2 c v set-nth-unsafe
    d2 d v set-nth-unsafe ; inline

:: blake2s-round ( v m s -- )
    v 0 4  8 12  0 s nth-unsafe m nth-unsafe  1 s nth-unsafe m nth-unsafe blake2s-g
    v 1 5  9 13  2 s nth-unsafe m nth-unsafe  3 s nth-unsafe m nth-unsafe blake2s-g
    v 2 6 10 14  4 s nth-unsafe m nth-unsafe  5 s nth-unsafe m nth-unsafe blake2s-g
    v 3 7 11 15  6 s nth-unsafe m nth-unsafe  7 s nth-unsafe m nth-unsafe blake2s-g
    v 0 5 10 15  8 s nth-unsafe m nth-unsafe  9 s nth-unsafe m nth-unsafe blake2s-g
    v 1 6 11 12 10 s nth-unsafe m nth-unsafe 11 s nth-unsafe m nth-unsafe blake2s-g
    v 2 7  8 13 12 s nth-unsafe m nth-unsafe 13 s nth-unsafe m nth-unsafe blake2s-g
    v 3 4  9 14 14 s nth-unsafe m nth-unsafe 15 s nth-unsafe m nth-unsafe blake2s-g ; inline

TYPED:: blake2s-compress-off ( h: uint-array v: uint-array m: uint-array buf: byte-array off: fixnum t: integer last?: boolean -- )
    buf off      read-u32-le  0 m set-nth-unsafe
    buf off  4 + read-u32-le  1 m set-nth-unsafe
    buf off  8 + read-u32-le  2 m set-nth-unsafe
    buf off 12 + read-u32-le  3 m set-nth-unsafe
    buf off 16 + read-u32-le  4 m set-nth-unsafe
    buf off 20 + read-u32-le  5 m set-nth-unsafe
    buf off 24 + read-u32-le  6 m set-nth-unsafe
    buf off 28 + read-u32-le  7 m set-nth-unsafe
    buf off 32 + read-u32-le  8 m set-nth-unsafe
    buf off 36 + read-u32-le  9 m set-nth-unsafe
    buf off 40 + read-u32-le 10 m set-nth-unsafe
    buf off 44 + read-u32-le 11 m set-nth-unsafe
    buf off 48 + read-u32-le 12 m set-nth-unsafe
    buf off 52 + read-u32-le 13 m set-nth-unsafe
    buf off 56 + read-u32-le 14 m set-nth-unsafe
    buf off 60 + read-u32-le 15 m set-nth-unsafe
    0 h nth-unsafe 0 v set-nth-unsafe
    1 h nth-unsafe 1 v set-nth-unsafe
    2 h nth-unsafe 2 v set-nth-unsafe
    3 h nth-unsafe 3 v set-nth-unsafe
    4 h nth-unsafe 4 v set-nth-unsafe
    5 h nth-unsafe 5 v set-nth-unsafe
    6 h nth-unsafe 6 v set-nth-unsafe
    7 h nth-unsafe 7 v set-nth-unsafe
    0x6a09e667  8 v set-nth-unsafe
    0xbb67ae85  9 v set-nth-unsafe
    0x3c6ef372 10 v set-nth-unsafe
    0xa54ff53a 11 v set-nth-unsafe
    0x510e527f t 32 bits bitxor 12 v set-nth-unsafe
    0x9b05688c t -32 shift 32 bits bitxor 13 v set-nth-unsafe
    0x1f83d9ab last? [ 0xffffffff bitxor ] when 14 v set-nth-unsafe
    0x5be0cd19 15 v set-nth-unsafe
    v m 0 blake2-sigma nth-unsafe blake2s-round
    v m 1 blake2-sigma nth-unsafe blake2s-round
    v m 2 blake2-sigma nth-unsafe blake2s-round
    v m 3 blake2-sigma nth-unsafe blake2s-round
    v m 4 blake2-sigma nth-unsafe blake2s-round
    v m 5 blake2-sigma nth-unsafe blake2s-round
    v m 6 blake2-sigma nth-unsafe blake2s-round
    v m 7 blake2-sigma nth-unsafe blake2s-round
    v m 8 blake2-sigma nth-unsafe blake2s-round
    v m 9 blake2-sigma nth-unsafe blake2s-round
    0 h nth-unsafe 0 v nth-unsafe bitxor  8 v nth-unsafe bitxor 0 h set-nth-unsafe
    1 h nth-unsafe 1 v nth-unsafe bitxor  9 v nth-unsafe bitxor 1 h set-nth-unsafe
    2 h nth-unsafe 2 v nth-unsafe bitxor 10 v nth-unsafe bitxor 2 h set-nth-unsafe
    3 h nth-unsafe 3 v nth-unsafe bitxor 11 v nth-unsafe bitxor 3 h set-nth-unsafe
    4 h nth-unsafe 4 v nth-unsafe bitxor 12 v nth-unsafe bitxor 4 h set-nth-unsafe
    5 h nth-unsafe 5 v nth-unsafe bitxor 13 v nth-unsafe bitxor 5 h set-nth-unsafe
    6 h nth-unsafe 6 v nth-unsafe bitxor 14 v nth-unsafe bitxor 6 h set-nth-unsafe
    7 h nth-unsafe 7 v nth-unsafe bitxor 15 v nth-unsafe bitxor 7 h set-nth-unsafe ;

: blake2s-compress ( h v m buf t last? -- )
    [ 0 ] 2dip blake2s-compress-off ; inline

TUPLE: blake2s-state < checksum-state
    { h uint-array }
    { v uint-array }
    { m uint-array }
    { buf byte-array }
    { buflen fixnum }
    { total integer }
    { digest-length fixnum }
    { block-size fixnum } ;

:: <blake2s-state> ( digest-length key -- state )
    digest-length 1 32 between? [ "BLAKE2s digest length must be 1..32" throw ] unless
    key length :> keylen
    keylen 0 32 between? [ "BLAKE2s key length must be 0..32" throw ] unless
    blake2s-iv clone :> h
    0 h nth-unsafe 0x01010000 keylen 8 shift bitor digest-length bitor bitxor
    0 h set-nth-unsafe
    64 <byte-array> :> buf
    keylen 0 > [
        keylen <iota> [| i | i key nth i buf set-nth-unsafe ] each
    ] when
    blake2s-state new-checksum-state
    h >>h
    16 <uint-array> >>v
    16 <uint-array> >>m
    buf >>buf
    keylen 0 > 64 0 ? >>buflen
    0 >>total
    digest-length >>digest-length
    64 >>block-size ;

:: blake2s-update ( state data -- state )
    data length :> len
    len 0 > [
        state h>> :> h
        state v>> :> v
        state m>> :> m
        state buf>> :> buf
        data byte-array? :> ba?
        0 [ dup len < ] [
            dup :> off
            state buflen>> 64 = [
                state total>> 64 + dup state total<<
                [ h v m buf 0 ] dip f blake2s-compress-off
                0 state buflen<<
            ] when
            ba? state buflen>> zero? and len off - 64 > and [
                state total>> 64 + dup state total<<
                [ h v m data off ] dip f blake2s-compress-off
                64 +
            ] [
                64 state buflen>> - len off - min :> take
                state buflen>> :> bpos
                take <iota> [| k |
                    off k + data nth bpos k + buf set-nth-unsafe
                ] each
                bpos take + state buflen<<
                take +
            ] if
        ] while drop
    ] when
    state ;

:: blake2s-finalize ( state -- bytes )
    state h>> clone :> h
    16 <uint-array> :> v
    16 <uint-array> :> m
    64 <byte-array> :> buf
    state buflen>> :> blen
    blen <iota> [| i |
        i state buf>> nth-unsafe i buf set-nth-unsafe
    ] each
    h v m buf state total>> blen + t blake2s-compress
    state digest-length>> :> outlen
    outlen <byte-array> :> out
    outlen <iota> [| i |
        i -2 shift h nth-unsafe
        i 3 bitand 3 shift neg shift
        0xff bitand
        i out set-nth-unsafe
    ] each
    out ;

MIXIN: blake2-checksum

PRIVATE>

SINGLETON: blake2b
SINGLETON: blake2s

TUPLE: blake2b-config { digest-length integer } { key sequence } ;
TUPLE: blake2s-config { digest-length integer } { key sequence } ;

: <blake2b> ( digest-length -- checksum )
    B{ } blake2b-config boa ;

: <blake2b-keyed> ( digest-length key -- checksum )
    blake2b-config boa ;

: <blake2s> ( digest-length -- checksum )
    B{ } blake2s-config boa ;

: <blake2s-keyed> ( digest-length key -- checksum )
    blake2s-config boa ;

INSTANCE: blake2b blake2-checksum
INSTANCE: blake2s blake2-checksum
INSTANCE: blake2b-config blake2-checksum
INSTANCE: blake2s-config blake2-checksum

M: blake2b-state clone
    call-next-method
    [ clone ] change-h
    [ clone ] change-v
    [ clone ] change-m
    [ clone ] change-buf ;

M: blake2s-state clone
    call-next-method
    [ clone ] change-h
    [ clone ] change-v
    [ clone ] change-m
    [ clone ] change-buf ;

M: blake2b initialize-checksum-state drop 64 B{ } <blake2b-state> ;
M: blake2b-config initialize-checksum-state
    [ digest-length>> ] [ key>> ] bi <blake2b-state> ;

M: blake2s initialize-checksum-state drop 32 B{ } <blake2s-state> ;
M: blake2s-config initialize-checksum-state
    [ digest-length>> ] [ key>> ] bi <blake2s-state> ;

M: blake2b-state add-checksum-bytes blake2b-update ;
M: blake2b-state get-checksum blake2b-finalize ;

M: blake2s-state add-checksum-bytes blake2s-update ;
M: blake2s-state get-checksum blake2s-finalize ;

M: blake2-checksum checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: blake2-checksum checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: blake2-checksum checksum
