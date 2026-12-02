! Copyright (C) 2008 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types byte-arrays checksums
checksums.common combinators.smart kernel kernel.private locals
math math.bitwise ranges sequences sequences.private
specialized-arrays typed ;
SPECIALIZED-ARRAY: uint
SPECIALIZED-ARRAY: ulong
IN: checksums.sha

MIXIN: sha
INSTANCE: sha block-checksum

SINGLETON: sha1
INSTANCE: sha1 sha

SINGLETON: sha-224
SINGLETON: sha-256
SINGLETON: sha-384
SINGLETON: sha-512
SINGLETON: sha-512/224
SINGLETON: sha-512/256

INSTANCE: sha-224 sha
INSTANCE: sha-256 sha
INSTANCE: sha-384 sha
INSTANCE: sha-512 sha
INSTANCE: sha-512/224 sha
INSTANCE: sha-512/256 sha

<PRIVATE

:: be32-at ( bytes off -- n )
    off     bytes nth-unsafe 24 shift
    off 1 + bytes nth-unsafe 16 shift bitor
    off 2 + bytes nth-unsafe 8 shift bitor
    off 3 + bytes nth-unsafe bitor ; inline

: rotr32 ( x n -- y )
    { fixnum fixnum } declare
    [ neg shift ] [ 32 swap - shift 32 bits ] 2bi bitor ; inline

: rotl32 ( x n -- y )
    { fixnum fixnum } declare
    [ shift 32 bits ] [ 32 - shift ] 2bi bitor ; inline

: add32 ( a b -- c )
    { fixnum fixnum } declare + 32 bits ; inline

:: write-uints-be ( uints count -- bytes )
    count 4 * <byte-array> :> out
    count <iota> [| i |
        i uints nth-unsafe :> v
        i 4 * :> off
        v -24 shift 0xff bitand off     out set-nth-unsafe
        v -16 shift 0xff bitand off 1 + out set-nth-unsafe
        v -8  shift 0xff bitand off 2 + out set-nth-unsafe
        v           0xff bitand off 3 + out set-nth-unsafe
    ] each
    out ;

:: be64-at ( bytes off -- n )
    bytes off be32-at 32 shift
    bytes off 4 + be32-at bitor ; inline

:: write-ulongs-be ( ulongs nbytes -- bytes )
    nbytes <byte-array> :> out
    nbytes <iota> [| i |
        i -3 shift ulongs nth-unsafe
        7 i 7 bitand - 3 shift neg shift 0xff bitand
        i out set-nth-unsafe
    ] each
    out ;

:: load-be64-16 ( bytes W -- )
    W { ulong-array } declare drop
    16 <iota> [| i |
        bytes i 8 * be64-at i W set-nth-unsafe
    ] each ; inline

:: copy-ulongs ( src dst n -- )
    src dst { ulong-array ulong-array } declare 2drop
    n <iota> [| i | i src nth-unsafe i dst set-nth-unsafe ] each ; inline

:: add-ulongs ( src dst n -- )
    src dst { ulong-array ulong-array } declare 2drop
    n <iota> [| i | i dst nth-unsafe i src nth-unsafe W+ i dst set-nth-unsafe ] each ; inline

: ch ( x y z -- x' )
    [ bitxor bitand ] keep bitxor ; inline

: maj ( x y z -- x' )
    [ [ bitand ] [ bitor ] 2bi ] dip bitand bitor ; inline

TYPED:: load-be32-16-ba ( ba: byte-array base: fixnum W: uint-array -- )
    0 [ dup 16 < ] [
        dup :> i
        base i 2 shift + :> off
        off     ba nth-unsafe 24 shift
        off 1 + ba nth-unsafe 16 shift bitor
        off 2 + ba nth-unsafe 8 shift bitor
        off 3 + ba nth-unsafe bitor
        i W set-nth-unsafe
        1 +
    ] while drop ;

:: load-be32-16 ( bytes W -- )
    bytes slice? [ bytes [ seq>> ] [ from>> ] bi ] [ bytes 0 ] if :> ( seq base )
    seq byte-array? [
        seq base W load-be32-16-ba
    ] [
        0 [ dup 16 < ] [
            dup :> i
            bytes i 2 shift be32-at i W set-nth-unsafe
            1 +
        ] while drop
    ] if ; inline

:: copy-uints ( src dst n -- )
    0 [ dup n < ] [
        dup :> i
        i src nth-unsafe i dst set-nth-unsafe
        1 +
    ] while drop ; inline

:: add-uints ( src dst n -- )
    0 [ dup n < ] [
        dup :> i
        i dst nth-unsafe i src nth-unsafe add32 i dst set-nth-unsafe
        1 +
    ] while drop ; inline

! ======================================================================
! SHA-1
! ======================================================================

TUPLE: sha1-state < block-checksum-state
    { H uint-array }
    { V uint-array }
    { W uint-array } ;

M: sha1-state clone
    call-next-method
    [ clone ] change-H
    5 <uint-array> >>V
    80 <uint-array> >>W ;

CONSTANT: initial-H-sha1
    uint-array{
        0x67452301
        0xefcdab89
        0x98badcfe
        0x10325476
        0xc3d2e1f0
    }

: <sha1-state> ( -- sha1-state )
    sha1-state new-checksum-state
        64 >>block-size
        initial-H-sha1 clone >>H
        5 <uint-array> >>V
        80 <uint-array> >>W ;

M: sha1 initialize-checksum-state drop <sha1-state> ;

:: sha1-step ( V temp -- )
    3 V nth-unsafe 4 V set-nth-unsafe
    2 V nth-unsafe 3 V set-nth-unsafe
    1 V nth-unsafe 30 rotl32 2 V set-nth-unsafe
    0 V nth-unsafe 1 V set-nth-unsafe
    temp 0 V set-nth-unsafe ; inline

TYPED:: sha1-compress-block ( W: uint-array V: uint-array H: uint-array -- )
    16 [ dup 80 < ] [
        dup :> i
        i 3 - W nth-unsafe
        i 8 - W nth-unsafe bitxor
        i 14 - W nth-unsafe bitxor
        i 16 - W nth-unsafe bitxor
        1 rotl32 i W set-nth-unsafe
        1 +
    ] while drop

    H V 5 copy-uints

    0 [ dup 20 < ] [
        dup :> i
        0 V nth-unsafe 5 rotl32
        1 V nth-unsafe :> b
        b 2 V nth-unsafe bitand b bitnot 32 bits 3 V nth-unsafe bitand bitor +
        4 V nth-unsafe + 0x5a827999 + i W nth-unsafe + 32 bits
        V swap sha1-step
        1 +
    ] while drop
    20 [ dup 40 < ] [
        dup :> i
        0 V nth-unsafe 5 rotl32
        1 V nth-unsafe 2 V nth-unsafe bitxor 3 V nth-unsafe bitxor +
        4 V nth-unsafe + 0x6ed9eba1 + i W nth-unsafe + 32 bits
        V swap sha1-step
        1 +
    ] while drop
    40 [ dup 60 < ] [
        dup :> i
        0 V nth-unsafe 5 rotl32
        1 V nth-unsafe :> b
        2 V nth-unsafe :> c
        3 V nth-unsafe :> d
        b c bitand b d bitand bitor c d bitand bitor +
        4 V nth-unsafe + 0x8f1bbcdc + i W nth-unsafe + 32 bits
        V swap sha1-step
        1 +
    ] while drop
    60 [ dup 80 < ] [
        dup :> i
        0 V nth-unsafe 5 rotl32
        1 V nth-unsafe 2 V nth-unsafe bitxor 3 V nth-unsafe bitxor +
        4 V nth-unsafe + 0xca62c1d6 + i W nth-unsafe + 32 bits
        V swap sha1-step
        1 +
    ] while drop

    V H 5 add-uints ;

M:: sha1-state checksum-block ( bytes state -- )
    state W>> :> W
    bytes W load-be32-16
    W state V>> state H>> sha1-compress-block ;

: checksum-last-block-64 ( state -- )
    [ bytes>> t ] [ bytes-read>> pad-last-block ] [ ] tri
    '[ _ checksum-block ] each ; inline

M: sha1-state get-checksum
    clone [ checksum-last-block-64 ] [ H>> 5 write-uints-be ] bi ;

! ======================================================================
! SHA-224 and SHA-256
! ======================================================================

TUPLE: sha2-short < block-checksum-state
    { H uint-array }
    { V uint-array }
    { W uint-array } ;

TUPLE: sha-224-state < sha2-short ;
TUPLE: sha-256-state < sha2-short ;

M: sha2-short clone
    call-next-method
    [ clone ] change-H
    8 <uint-array> >>V
    64 <uint-array> >>W ;

CONSTANT: initial-H-224
    uint-array{
        0xc1059ed8 0x367cd507 0x3070dd17 0xf70e5939
        0xffc00b31 0x68581511 0x64f98fa7 0xbefa4fa4
    }

CONSTANT: initial-H-256
    uint-array{
        0x6a09e667 0xbb67ae85 0x3c6ef372 0xa54ff53a
        0x510e527f 0x9b05688c 0x1f83d9ab 0x5be0cd19
    }

CONSTANT: K-256
    uint-array{
        0x428a2f98 0x71374491 0xb5c0fbcf 0xe9b5dba5
        0x3956c25b 0x59f111f1 0x923f82a4 0xab1c5ed5
        0xd807aa98 0x12835b01 0x243185be 0x550c7dc3
        0x72be5d74 0x80deb1fe 0x9bdc06a7 0xc19bf174
        0xe49b69c1 0xefbe4786 0x0fc19dc6 0x240ca1cc
        0x2de92c6f 0x4a7484aa 0x5cb0a9dc 0x76f988da
        0x983e5152 0xa831c66d 0xb00327c8 0xbf597fc7
        0xc6e00bf3 0xd5a79147 0x06ca6351 0x14292967
        0x27b70a85 0x2e1b2138 0x4d2c6dfc 0x53380d13
        0x650a7354 0x766a0abb 0x81c2c92e 0x92722c85
        0xa2bfe8a1 0xa81a664b 0xc24b8b70 0xc76c51a3
        0xd192e819 0xd6990624 0xf40e3585 0x106aa070
        0x19a4c116 0x1e376c08 0x2748774c 0x34b0bcb5
        0x391c0cb3 0x4ed8aa4a 0x5b9cca4f 0x682e6ff3
        0x748f82ee 0x78a5636f 0x84c87814 0x8cc70208
        0x90befffa 0xa4506ceb 0xbef9a3f7 0xc67178f2
    }

: <sha-224-state> ( -- sha-224-state )
    sha-224-state new-checksum-state
        64 >>block-size
        initial-H-224 clone >>H
        8 <uint-array> >>V
        64 <uint-array> >>W ;

: <sha-256-state> ( -- sha-256-state )
    sha-256-state new-checksum-state
        64 >>block-size
        initial-H-256 clone >>H
        8 <uint-array> >>V
        64 <uint-array> >>W ;

M: sha-224 initialize-checksum-state drop <sha-224-state> ;
M: sha-256 initialize-checksum-state drop <sha-256-state> ;

: s0-256 ( x -- x' )
    { fixnum } declare
    [ 7 rotr32 ] [ 18 rotr32 ] [ -3 shift ] tri bitxor bitxor ; inline

: s1-256 ( x -- x' )
    { fixnum } declare
    [ 17 rotr32 ] [ 19 rotr32 ] [ -10 shift ] tri bitxor bitxor ; inline

: S0-256 ( x -- x' )
    { fixnum } declare
    [ 2 rotr32 ] [ 13 rotr32 ] [ 22 rotr32 ] tri bitxor bitxor ; inline

: S1-256 ( x -- x' )
    { fixnum } declare
    [ 6 rotr32 ] [ 11 rotr32 ] [ 25 rotr32 ] tri bitxor bitxor ; inline

: ch32 ( x y z -- x' )
    { fixnum fixnum fixnum } declare
    [ bitxor bitand ] keep bitxor ; inline

: maj32 ( x y z -- x' )
    { fixnum fixnum fixnum } declare
    [ [ bitand ] [ bitor ] 2bi ] dip bitand bitor ; inline

TYPED:: sha256-compress-block ( W: uint-array V: uint-array H: uint-array -- )
    16 [ dup 64 < ] [
        dup :> i
        i 16 - W nth-unsafe
        i 15 - W nth-unsafe s0-256 +
        i 7 - W nth-unsafe +
        i 2 - W nth-unsafe s1-256 + 32 bits
        i W set-nth-unsafe
        1 +
    ] while drop

    H V 8 copy-uints

    0 [ dup 64 < ] [
        dup :> i
        0 V nth-unsafe :> a
        1 V nth-unsafe :> b
        2 V nth-unsafe :> c
        3 V nth-unsafe :> d
        4 V nth-unsafe :> e
        5 V nth-unsafe :> f
        6 V nth-unsafe :> g
        7 V nth-unsafe :> h
        h e S1-256 + e f g ch32 + i K-256 nth-unsafe + i W nth-unsafe + 32 bits :> t1
        a S0-256 a b c maj32 + 32 bits :> t2
        g 7 V set-nth-unsafe
        f 6 V set-nth-unsafe
        e 5 V set-nth-unsafe
        d t1 add32 4 V set-nth-unsafe
        c 3 V set-nth-unsafe
        b 2 V set-nth-unsafe
        a 1 V set-nth-unsafe
        t1 t2 add32 0 V set-nth-unsafe
        1 +
    ] while drop

    V H 8 add-uints ;

M:: sha2-short checksum-block ( bytes state -- )
    state W>> :> W
    bytes W load-be32-16
    W state V>> state H>> sha256-compress-block ;

M: sha-224-state get-checksum
    clone [ checksum-last-block-64 ] [ H>> 7 write-uints-be ] bi ;

M: sha-256-state get-checksum
    clone [ checksum-last-block-64 ] [ H>> 8 write-uints-be ] bi ;

! ======================================================================
! SHA-384, SHA-512, SHA-512/224, SHA-512/256
! ======================================================================

TUPLE: sha2-long < block-checksum-state
    { H ulong-array }
    { V ulong-array }
    { W ulong-array } ;

TUPLE: sha-384-state < sha2-long ;
TUPLE: sha-512-state < sha2-long ;
TUPLE: sha-512/224-state < sha2-long ;
TUPLE: sha-512/256-state < sha2-long ;

M: sha2-long clone
    call-next-method
    [ clone ] change-H
    8 <ulong-array> >>V
    80 <ulong-array> >>W ;

CONSTANT: initial-H-384
    ulong-array{
        0xcbbb9d5dc1059ed8
        0x629a292a367cd507
        0x9159015a3070dd17
        0x152fecd8f70e5939
        0x67332667ffc00b31
        0x8eb44a8768581511
        0xdb0c2e0d64f98fa7
        0x47b5481dbefa4fa4
    }

CONSTANT: initial-H-512
    ulong-array{
        0x6a09e667f3bcc908
        0xbb67ae8584caa73b
        0x3c6ef372fe94f82b
        0xa54ff53a5f1d36f1
        0x510e527fade682d1
        0x9b05688c2b3e6c1f
        0x1f83d9abfb41bd6b
        0x5be0cd19137e2179
    }

CONSTANT: initial-H-512/224
    ulong-array{
        0x8c3d37c819544da2
        0x73e1996689dcd4d6
        0x1dfab7ae32ff9c82
        0x679dd514582f9fcf
        0x0f6d2b697bd44da8
        0x77e36f7304c48942
        0x3f9d85a86a1d36c8
        0x1112e6ad91d692a1
    }

CONSTANT: initial-H-512/256
    ulong-array{
        0x22312194fc2bf72c
        0x9f555fa3c84c64c2
        0x2393b86b6f53b151
        0x963877195940eabd
        0x96283ee2a88effe3
        0xbe5e1e2553863992
        0x2b0199fc2c85b8aa
        0x0eb72ddc81c52ca2
    }

CONSTANT: K-512
    ulong-array{
        0x428a2f98d728ae22 0x7137449123ef65cd 0xb5c0fbcfec4d3b2f 0xe9b5dba58189dbbc
        0x3956c25bf348b538 0x59f111f1b605d019 0x923f82a4af194f9b 0xab1c5ed5da6d8118
        0xd807aa98a3030242 0x12835b0145706fbe 0x243185be4ee4b28c 0x550c7dc3d5ffb4e2
        0x72be5d74f27b896f 0x80deb1fe3b1696b1 0x9bdc06a725c71235 0xc19bf174cf692694
        0xe49b69c19ef14ad2 0xefbe4786384f25e3 0x0fc19dc68b8cd5b5 0x240ca1cc77ac9c65
        0x2de92c6f592b0275 0x4a7484aa6ea6e483 0x5cb0a9dcbd41fbd4 0x76f988da831153b5
        0x983e5152ee66dfab 0xa831c66d2db43210 0xb00327c898fb213f 0xbf597fc7beef0ee4
        0xc6e00bf33da88fc2 0xd5a79147930aa725 0x06ca6351e003826f 0x142929670a0e6e70
        0x27b70a8546d22ffc 0x2e1b21385c26c926 0x4d2c6dfc5ac42aed 0x53380d139d95b3df
        0x650a73548baf63de 0x766a0abb3c77b2a8 0x81c2c92e47edaee6 0x92722c851482353b
        0xa2bfe8a14cf10364 0xa81a664bbc423001 0xc24b8b70d0f89791 0xc76c51a30654be30
        0xd192e819d6ef5218 0xd69906245565a910 0xf40e35855771202a 0x106aa07032bbd1b8
        0x19a4c116b8d2d0c8 0x1e376c085141ab53 0x2748774cdf8eeb99 0x34b0bcb5e19b48a8
        0x391c0cb3c5c95a63 0x4ed8aa4ae3418acb 0x5b9cca4f7763e373 0x682e6ff3d6b2b8a3
        0x748f82ee5defb2fc 0x78a5636f43172f60 0x84c87814a1f0ab72 0x8cc702081a6439ec
        0x90befffa23631e28 0xa4506cebde82bde9 0xbef9a3f7b2c67915 0xc67178f2e372532b
        0xca273eceea26619c 0xd186b8c721c0c207 0xeada7dd6cde0eb1e 0xf57d4f7fee6ed178
        0x06f067aa72176fba 0x0a637dc5a2c898a6 0x113f9804bef90dae 0x1b710b35131c471b
        0x28db77f523047d84 0x32caab7b40c72493 0x3c9ebe0a15c9bebc 0x431d67c49c100d4c
        0x4cc5d4becb3e42b6 0x597f299cfc657e2a 0x5fcb6fab3ad6faec 0x6c44198c4a475817
    }

: <sha-384-state> ( -- sha-384-state )
    sha-384-state new-checksum-state
        128 >>block-size
        initial-H-384 clone >>H
        8 <ulong-array> >>V
        80 <ulong-array> >>W ;

: <sha-512-state> ( -- sha-512-state )
    sha-512-state new-checksum-state
        128 >>block-size
        initial-H-512 clone >>H
        8 <ulong-array> >>V
        80 <ulong-array> >>W ;

: <sha-512/224-state> ( -- sha-512/224-state )
    sha-512/224-state new-checksum-state
        128 >>block-size
        initial-H-512/224 clone >>H
        8 <ulong-array> >>V
        80 <ulong-array> >>W ;

: <sha-512/256-state> ( -- sha-512/256-state )
    sha-512/256-state new-checksum-state
        128 >>block-size
        initial-H-512/256 clone >>H
        8 <ulong-array> >>V
        80 <ulong-array> >>W ;

M: sha-384 initialize-checksum-state drop <sha-384-state> ;
M: sha-512 initialize-checksum-state drop <sha-512-state> ;
M: sha-512/224 initialize-checksum-state drop <sha-512/224-state> ;
M: sha-512/256 initialize-checksum-state drop <sha-512/256-state> ;

: s0-512 ( x -- x' )
    [ [ -1 bitroll-64 ] [ -8 bitroll-64 ] [ -7 shift ] tri ]
    [ bitxor ] reduce-outputs ; inline

: s1-512 ( x -- x' )
    [ [ -19 bitroll-64 ] [ -61 bitroll-64 ] [ -6 shift ] tri ]
    [ bitxor ] reduce-outputs ; inline

: S0-512 ( x -- x' )
    [ [ -28 bitroll-64 ] [ -34 bitroll-64 ] [ -39 bitroll-64 ] tri ]
    [ bitxor ] reduce-outputs ; inline

: S1-512 ( x -- x' )
    [ [ -14 bitroll-64 ] [ -18 bitroll-64 ] [ -41 bitroll-64 ] tri ]
    [ bitxor ] reduce-outputs ; inline

:: sha512-round ( i V W -- )
    V W { ulong-array ulong-array } declare 2drop
    0 V nth-unsafe :> a
    1 V nth-unsafe :> b
    2 V nth-unsafe :> c
    3 V nth-unsafe :> d
    4 V nth-unsafe :> e
    5 V nth-unsafe :> f
    6 V nth-unsafe :> g
    7 V nth-unsafe :> h
    h e S1-512 W+ e f g ch W+ i K-512 nth-unsafe W+ i W nth-unsafe W+ :> t1
    a S0-512 a b c maj W+ :> t2
    g 7 V set-nth-unsafe
    f 6 V set-nth-unsafe
    e 5 V set-nth-unsafe
    d t1 W+ 4 V set-nth-unsafe
    c 3 V set-nth-unsafe
    b 2 V set-nth-unsafe
    a 1 V set-nth-unsafe
    t1 t2 W+ 0 V set-nth-unsafe ; inline

:: sha512-compress ( bytes state -- )
    state W>> :> W
    state V>> :> V
    state H>> :> H
    W V H { ulong-array ulong-array ulong-array } declare 3drop
    bytes W load-be64-16
    16 80 [a..b) [| i |
        i 16 - W nth-unsafe
        i 15 - W nth-unsafe s0-512 W+
        i 7 - W nth-unsafe W+
        i 2 - W nth-unsafe s1-512 W+
        i W set-nth-unsafe
    ] each
    H V 8 copy-ulongs
    80 <iota> [| i | i V W sha512-round ] each
    V H 8 add-ulongs ;

M: sha2-long checksum-block
    sha512-compress ;

: checksum-last-block-128 ( state -- )
    [ bytes>> t ] [ bytes-read>> pad-last-block-128 ] [ ] tri
    '[ _ checksum-block ] each ; inline

M: sha-384-state get-checksum
    clone [ checksum-last-block-128 ] [ H>> 48 write-ulongs-be ] bi ;

M: sha-512-state get-checksum
    clone [ checksum-last-block-128 ] [ H>> 64 write-ulongs-be ] bi ;

M: sha-512/224-state get-checksum
    clone [ checksum-last-block-128 ] [ H>> 28 write-ulongs-be ] bi ;

M: sha-512/256-state get-checksum
    clone [ checksum-last-block-128 ] [ H>> 32 write-ulongs-be ] bi ;

PRIVATE>
