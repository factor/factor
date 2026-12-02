! Copyright (C) 2014 John Benediktsson.
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.accessors alien.c-types alien.data
byte-arrays checksums combinators kernel kernel.private locals
math math.bitwise math.order ranges sequences sequences.private
specialized-arrays ;
SPECIALIZED-ARRAY: uint

IN: checksums.xxhash

TUPLE: xxhash seed ;
C: <xxhash> xxhash

TUPLE: xxhash-64 seed ;
C: <xxhash-64> xxhash-64

TUPLE: xxhash3-64 seed ;
C: <xxhash3-64> xxhash3-64

TUPLE: xxhash3-128 seed ;
C: <xxhash3-128> xxhash3-128

<PRIVATE

! XXH32 constants
CONSTANT: prime32-1 2654435761
CONSTANT: prime32-2 2246822519
CONSTANT: prime32-3 3266489917
CONSTANT: prime32-4 668265263
CONSTANT: prime32-5 374761393

! XXH64 / XXH3 constants
CONSTANT: prime64-1 0x9E3779B185EBCA87
CONSTANT: prime64-2 0xC2B2AE3D27D4EB4F
CONSTANT: prime64-3 0x165667B19E3779F9
CONSTANT: prime64-4 0x85EBCA77C2B2AE63
CONSTANT: prime64-5 0x27D4EB2F165667C5
CONSTANT: prime-mx1 0x165667919E3779F9
CONSTANT: prime-mx2 0x9FB21C651E98DF25

CONSTANT: xxh3-ksecret B{
    0xb8 0xfe 0x6c 0x39 0x23 0xa4 0x4b 0xbe 0x7c 0x01 0x81 0x2c 0xf7 0x21 0xad 0x1c
    0xde 0xd4 0x6d 0xe9 0x83 0x90 0x97 0xdb 0x72 0x40 0xa4 0xa4 0xb7 0xb3 0x67 0x1f
    0xcb 0x79 0xe6 0x4e 0xcc 0xc0 0xe5 0x78 0x82 0x5a 0xd0 0x7d 0xcc 0xff 0x72 0x21
    0xb8 0x08 0x46 0x74 0xf7 0x43 0x24 0x8e 0xe0 0x35 0x90 0xe6 0x81 0x3a 0x26 0x4c
    0x3c 0x28 0x52 0xbb 0x91 0xc3 0x00 0xcb 0x88 0xd0 0x65 0x8b 0x1b 0x53 0x2e 0xa3
    0x71 0x64 0x48 0x97 0xa2 0x0d 0xf9 0x4e 0x38 0x19 0xef 0x46 0xa9 0xde 0xac 0xd8
    0xa8 0xfa 0x76 0x3f 0xe3 0x9c 0x34 0x3f 0xf9 0xdc 0xbb 0xc7 0xc7 0x0b 0x4f 0x1d
    0x8a 0x51 0xe0 0x4b 0xcd 0xb4 0x59 0x31 0xc8 0x9f 0x7e 0xc9 0xd9 0x78 0x73 0x64
    0xea 0xc5 0xac 0x83 0x34 0xd3 0xeb 0xc3 0xc5 0x81 0xa0 0xff 0xfa 0x13 0x63 0xeb
    0x17 0x0d 0xdd 0x51 0xb7 0xf0 0xda 0x49 0xd3 0x16 0x55 0x26 0x29 0xd4 0x68 0x9e
    0x2b 0x16 0xbe 0x58 0x7d 0x47 0xa1 0xfc 0x8f 0xf8 0xb8 0xd1 0x7a 0xd0 0x31 0xce
    0x45 0xcb 0x3a 0x8f 0x95 0x16 0x04 0x28 0xaf 0xd7 0xfb 0xca 0xbb 0x4b 0x40 0x7e
}

:: rd32-slow ( bytes offset -- n )
    offset     bytes nth
    offset 1 + bytes nth 8 shift bitor
    offset 2 + bytes nth 16 shift bitor
    offset 3 + bytes nth 24 shift bitor ; inline

: rd32 ( bytes offset -- n )
    over byte-array? alien.data:little-endian? and
    [ alien-unsigned-4 ] [ rd32-slow ] if ; inline

: rd64 ( bytes offset -- n )
    over byte-array? alien.data:little-endian? and [
        alien-unsigned-8
    ] [
        [ rd32-slow ] [ 4 + rd32-slow 32 shift ] 2bi bitor
    ] if ; inline

: swap32 ( n -- n' )
    {
        [ 0x000000ff bitand 24 shift ]
        [ 0x0000ff00 bitand 8 shift ]
        [ 0x00ff0000 bitand -8 shift ]
        [ 0xff000000 bitand -24 shift ]
    } cleave bitor bitor bitor ; inline

: swap64 ( n -- n' )
    [ 32 bits swap32 32 shift ]
    [ -32 shift 32 bits swap32 ] bi bitor ; inline

! ======================================================================
! XXH32 (streaming + one-shot)
! ======================================================================

: xxh32-round ( acc lane -- acc' )
    prime32-2 w* w+ 13 bitroll-32 prime32-1 w* ; inline

: xxh32-avalanche ( h -- h' )
    [ -15 shift ] [ bitxor ] bi prime32-2 w*
    [ -13 shift ] [ bitxor ] bi prime32-3 w*
    [ -16 shift ] [ bitxor ] bi ; inline

:: xxh32-finish-tail ( h tail -- value )
    tail length :> len
    len dup 4 mod - :> len/4
    h :> acc!
    0 :> i!
    [ i len/4 < ] [
        acc tail i rd32 prime32-3 w* w+ 17 bitroll-32 prime32-4 w* acc!
        i 4 + i!
    ] while
    [ i len < ] [
        acc i tail nth prime32-5 w* w+ 11 bitroll-32 prime32-1 w* acc!
        i 1 + i!
    ] while
    acc xxh32-avalanche ;

TUPLE: xxhash-state < checksum-state
    { seed fixnum }
    { v1 fixnum }
    { v2 fixnum }
    { v3 fixnum }
    { v4 fixnum }
    { total-len integer } ;

: xxh32-round-fix ( acc lane -- acc' )
    { fixnum fixnum } declare
    prime32-2 w* w+ 13 bitroll-32 prime32-1 w* ; inline

:: xxh32-stripes-ba ( v1 v2 v3 v4 data pos end -- v1' v2' v3' v4' )
    4 <uint-array> :> v
    v1 0 v set-nth-unsafe
    v2 1 v set-nth-unsafe
    v3 2 v set-nth-unsafe
    v4 3 v set-nth-unsafe
    pos [ dup end < ] [
        dup :> off
        0 v nth-unsafe data off      alien-unsigned-4 xxh32-round-fix 0 v set-nth-unsafe
        1 v nth-unsafe data off 4 +  alien-unsigned-4 xxh32-round-fix 1 v set-nth-unsafe
        2 v nth-unsafe data off 8 +  alien-unsigned-4 xxh32-round-fix 2 v set-nth-unsafe
        3 v nth-unsafe data off 12 + alien-unsigned-4 xxh32-round-fix 3 v set-nth-unsafe
        16 +
    ] while drop
    0 v nth-unsafe 1 v nth-unsafe 2 v nth-unsafe 3 v nth-unsafe ;

:: xxh32-process-stripe ( state seq offset -- )
    state v1>> seq offset      rd32 xxh32-round state v1<<
    state v2>> seq offset 4 +  rd32 xxh32-round state v2<<
    state v3>> seq offset 8 +  rd32 xxh32-round state v3<<
    state v4>> seq offset 12 + rd32 xxh32-round state v4<< ; inline

:: xxh32-consume ( state data -- state )
    data length :> len
    len 0 > [
        state [ len + ] change-total-len drop
        state bytes>> :> buf
        0 :> pos!
        buf length 0 > [
            16 buf length - len min :> need
            0 need data <slice> buf push-all
            need pos!
            buf length 16 = [
                state buf 0 xxh32-process-stripe
                buf delete-all
            ] when
        ] when
        len pos - dup 16 mod - pos + :> end
        end pos > [
            data byte-array? alien.data:little-endian? and [
                state v1>> state v2>> state v3>> state v4>>
                data pos end xxh32-stripes-ba
                state v4<< state v3<< state v2<< state v1<<
                end pos!
            ] [
                [ pos end < ] [
                    state data pos xxh32-process-stripe
                    pos 16 + pos!
                ] while
            ] if
        ] when
        pos len < [
            pos len data <slice> buf push-all
        ] when
    ] when
    state ;

! ======================================================================
! XXH64 (streaming + one-shot)
! ======================================================================

: xxh64-round ( acc lane -- acc' )
    prime64-2 W* W+ 31 bitroll-64 prime64-1 W* ; inline

: xxh64-merge-round ( acc val -- acc' )
    0 swap xxh64-round bitxor prime64-1 W* prime64-4 W+ ; inline

: xxh64-avalanche ( h -- h' )
    64 bits
    [ -33 shift ] [ bitxor ] bi prime64-2 W*
    [ -29 shift ] [ bitxor ] bi prime64-3 W*
    [ -32 shift ] [ bitxor ] bi ; inline

:: xxh64-finish-tail ( h tail -- value )
    tail length :> len
    h :> acc!
    0 :> i!
    [ i 8 + len <= ] [
        acc 0 tail i rd64 xxh64-round bitxor 27 bitroll-64 prime64-1 W* prime64-4 W+ acc!
        i 8 + i!
    ] while
    [ i 4 + len <= ] [
        acc tail i rd32 prime64-1 W* bitxor 23 bitroll-64 prime64-2 W* prime64-3 W+ acc!
        i 4 + i!
    ] while
    [ i len < ] [
        acc i tail nth prime64-5 W* bitxor 11 bitroll-64 prime64-1 W* acc!
        i 1 + i!
    ] while
    acc xxh64-avalanche ;

TUPLE: xxhash-64-state < checksum-state
    seed v1 v2 v3 v4 total-len ;

:: xxh64-process-stripe ( state seq offset -- )
    state v1>> seq offset      rd64 xxh64-round state v1<<
    state v2>> seq offset 8 +  rd64 xxh64-round state v2<<
    state v3>> seq offset 16 + rd64 xxh64-round state v3<<
    state v4>> seq offset 24 + rd64 xxh64-round state v4<< ; inline

:: xxh64-consume ( state data -- state )
    data length :> len
    len 0 > [
        state [ len + ] change-total-len drop
        state bytes>> :> buf
        0 :> pos!
        buf length 0 > [
            32 buf length - len min :> need
            0 need data <slice> buf push-all
            need pos!
            buf length 32 = [
                state buf 0 xxh64-process-stripe
                buf delete-all
            ] when
        ] when
        [ pos 32 + len <= ] [
            state data pos xxh64-process-stripe
            pos 32 + pos!
        ] while
        pos len < [
            pos len data <slice> buf push-all
        ] when
    ] when
    state ;

! ======================================================================
! XXH3 (64-bit and 128-bit)
! ======================================================================

: mul64-128 ( a b -- lo hi )
    [ 64 bits ] bi@ * [ 64 bits ] [ -64 shift ] bi ; inline

: mul128-fold64 ( a b -- n )
    mul64-128 bitxor ; inline

: xxh3-avalanche ( h -- h' )
    64 bits
    [ -37 shift ] [ bitxor ] bi prime-mx1 W*
    [ -32 shift ] [ bitxor ] bi ; inline

: xxh3-rrmxmx ( h len -- h' )
    [
        64 bits
        dup 49 bitroll-64 over 24 bitroll-64 bitxor bitxor
        prime-mx2 W*
        dup -35 shift
    ] dip W+ bitxor
    prime-mx2 W*
    [ -28 shift ] [ bitxor ] bi ; inline

:: xxh3-mix16b ( data off secret soff seed -- n )
    data off rd64 secret soff rd64 seed W+ bitxor
    data off 8 + rd64 secret soff 8 + rd64 seed W- bitxor
    mul128-fold64 ; inline

:: xxh3-mix32b ( lo hi d1 off1 d2 off2 secret soff seed -- lo' hi' )
    lo d1 off1 secret soff seed xxh3-mix16b W+
    d2 off2 rd64 d2 off2 8 + rd64 W+ bitxor :> lo'
    hi d2 off2 secret soff 16 + seed xxh3-mix16b W+
    d1 off1 rd64 d1 off1 8 + rd64 W+ bitxor :> hi'
    lo' hi' ; inline

:: xxh3-write-le64 ( n bytes off -- )
    8 <iota> [| j |
        n j -8 * shift 0xff bitand off j + bytes set-nth-unsafe
    ] each ; inline

:: xxh3-derive-secret ( seed -- secret )
    seed zero? [ xxh3-ksecret ] [
        192 <byte-array> :> out
        12 <iota> [| idx |
            idx 16 * :> off
            xxh3-ksecret off rd64 seed W+ out off xxh3-write-le64
            xxh3-ksecret off 8 + rd64 seed W- out off 8 + xxh3-write-le64
        ] each
        out
    ] if ;

: xxh3-init-acc ( -- acc )
    {
        0xC2B2AE3D
        0x9E3779B185EBCA87
        0xC2B2AE3D27D4EB4F
        0x165667B19E3779F9
        0x85EBCA77C2B2AE63
        0x85EBCA77
        0x27D4EB2F165667C5
        0x9E3779B1
    } clone ; inline

:: xxh3-accumulate-512 ( acc data off secret soff -- )
    8 <iota> [| i |
        data off i 8 * + rd64 :> dv
        dv secret soff i 8 * + rd64 bitxor :> dk
        i 1 bitxor :> i'
        i' acc nth-unsafe dv W+ i' acc set-nth-unsafe
        i acc nth-unsafe dk 32 bits dk -32 shift * W+ i acc set-nth-unsafe
    ] each ;

:: xxh3-scramble-acc ( acc secret soff -- )
    8 <iota> [| i |
        i acc nth-unsafe
        dup -47 shift bitxor
        secret soff i 8 * + rd64 bitxor
        prime32-1 W*
        i acc set-nth-unsafe
    ] each ;

:: xxh3-merge-accs ( acc secret soff start -- h )
    start 64 bits :> r!
    4 <iota> [| i |
        i 2 * acc nth-unsafe secret soff i 16 * + rd64 bitxor
        i 2 * 1 + acc nth-unsafe secret soff i 16 * + 8 + rd64 bitxor
        mul128-fold64 r W+ r!
    ] each
    r xxh3-avalanche ;

:: xxh3-hash-long-accs ( data secret -- acc )
    data length :> len
    xxh3-init-acc :> acc
    len 1 - 1024 /i :> nb-blocks
    nb-blocks <iota> [| b |
        b 1024 * :> boff
        16 <iota> [| s |
            acc data boff s 64 * + secret s 8 * xxh3-accumulate-512
        ] each
        acc secret 128 xxh3-scramble-acc
    ] each
    len 1 - nb-blocks 1024 * - 64 /i :> nb-stripes
    nb-stripes <iota> [| s |
        acc data nb-blocks 1024 * s 64 * + secret s 8 * xxh3-accumulate-512
    ] each
    acc data len 64 - secret 121 xxh3-accumulate-512
    acc ;

:: xxh3-64-bytes ( data seed -- value )
    data length :> len
    seed 64 bits :> s
    {
        { [ len 16 <= ] [
            {
                { [ len 8 > ] [
                    xxh3-ksecret 24 rd64 xxh3-ksecret 32 rd64 bitxor s W+ :> bf1
                    xxh3-ksecret 40 rd64 xxh3-ksecret 48 rd64 bitxor s W- :> bf2
                    data 0 rd64 bf1 bitxor :> in-lo
                    data len 8 - rd64 bf2 bitxor :> in-hi
                    len in-lo swap64 W+ in-hi W+ in-lo in-hi mul128-fold64 W+
                    xxh3-avalanche
                ] }
                { [ len 4 >= ] [
                    s dup 32 bits swap32 32 shift bitxor :> s'
                    data 0 rd32 :> in1
                    data len 4 - rd32 :> in2
                    xxh3-ksecret 8 rd64 xxh3-ksecret 16 rd64 bitxor s' W- :> bf
                    in2 in1 32 shift + bf bitxor len xxh3-rrmxmx
                ] }
                { [ len 0 > ] [
                    0 data nth :> c1
                    len -1 shift data nth :> c2
                    len 1 - data nth :> c3
                    c1 16 shift c2 24 shift bitor c3 bitor len 8 shift bitor :> combined
                    xxh3-ksecret 0 rd32 xxh3-ksecret 4 rd32 bitxor s W+ :> bf
                    combined bf bitxor xxh64-avalanche
                ] }
                [
                    s xxh3-ksecret 56 rd64 bitxor xxh3-ksecret 64 rd64 bitxor
                    xxh64-avalanche
                ]
            } cond
        ] }
        { [ len 128 <= ] [
            len prime64-1 W* :> acc!
            len 32 > [
                len 64 > [
                    len 96 > [
                        acc data 48 xxh3-ksecret 96 s xxh3-mix16b W+
                        data len 64 - xxh3-ksecret 112 s xxh3-mix16b W+ acc!
                    ] when
                    acc data 32 xxh3-ksecret 64 s xxh3-mix16b W+
                    data len 48 - xxh3-ksecret 80 s xxh3-mix16b W+ acc!
                ] when
                acc data 16 xxh3-ksecret 32 s xxh3-mix16b W+
                data len 32 - xxh3-ksecret 48 s xxh3-mix16b W+ acc!
            ] when
            acc data 0 xxh3-ksecret 0 s xxh3-mix16b W+
            data len 16 - xxh3-ksecret 16 s xxh3-mix16b W+
            xxh3-avalanche
        ] }
        { [ len 240 <= ] [
            len prime64-1 W* :> acc!
            len 16 /i :> nr
            8 <iota> [| i |
                acc data i 16 * xxh3-ksecret i 16 * s xxh3-mix16b W+ acc!
            ] each
            acc xxh3-avalanche acc!
            8 nr [a..b) [| i |
                acc data i 16 * xxh3-ksecret i 8 - 16 * 3 + s xxh3-mix16b W+ acc!
            ] each
            acc data len 16 - xxh3-ksecret 119 s xxh3-mix16b W+
            xxh3-avalanche
        ] }
        [
            s xxh3-derive-secret :> sec
            data sec xxh3-hash-long-accs
            sec 11 len prime64-1 W* xxh3-merge-accs
        ]
    } cond ;

:: xxh3-128-bytes ( data seed -- value )
    data length :> len
    seed 64 bits :> s
    {
        { [ len 16 <= ] [
            {
                { [ len 8 > ] [
                    xxh3-ksecret 32 rd64 xxh3-ksecret 40 rd64 bitxor s W- :> bf1
                    xxh3-ksecret 48 rd64 xxh3-ksecret 56 rd64 bitxor s W+ :> bf2
                    data 0 rd64 :> in-lo
                    data len 8 - rd64 :> in-hi
                    in-lo in-hi bitxor bf1 bitxor prime64-1 mul64-128 :> ( lo0 hi0 )
                    lo0 len 1 - 54 shift W+ :> lo1
                    in-hi bf2 bitxor :> in-hi'
                    hi0 in-hi' W+ in-hi' 32 bits prime32-2 1 - W* W+ :> hi1
                    lo1 hi1 swap64 bitxor :> lo2
                    lo2 prime64-2 mul64-128 :> ( lo3 hi3 )
                    hi3 hi1 prime64-2 W* W+ :> hi4
                    hi4 xxh3-avalanche 64 shift lo3 xxh3-avalanche bitor
                ] }
                { [ len 4 >= ] [
                    s dup 32 bits swap32 32 shift bitxor :> s'
                    data 0 rd32 :> in-lo
                    data len 4 - rd32 :> in-hi
                    in-lo in-hi 32 shift + :> in64
                    xxh3-ksecret 16 rd64 xxh3-ksecret 24 rd64 bitxor s' W+ :> bf
                    in64 bf bitxor prime64-1 len 2 shift W+ mul64-128 :> ( lo0 hi0 )
                    hi0 lo0 1 shift W+ :> hi1
                    lo0 hi1 -3 shift bitxor
                    dup -35 shift bitxor prime-mx2 W*
                    dup -28 shift bitxor :> lo1
                    hi1 xxh3-avalanche 64 shift lo1 bitor
                ] }
                { [ len 0 > ] [
                    0 data nth :> c1
                    len -1 shift data nth :> c2
                    len 1 - data nth :> c3
                    c1 16 shift c2 24 shift bitor c3 bitor len 8 shift bitor :> combinedl
                    combinedl swap32 13 bitroll-32 :> combinedh
                    xxh3-ksecret 0 rd32 xxh3-ksecret 4 rd32 bitxor s W+ :> bfl
                    xxh3-ksecret 8 rd32 xxh3-ksecret 12 rd32 bitxor s W- :> bfh
                    combinedh bfh bitxor xxh64-avalanche 64 shift
                    combinedl bfl bitxor xxh64-avalanche bitor
                ] }
                [
                    s xxh3-ksecret 64 rd64 bitxor xxh3-ksecret 72 rd64 bitxor :> bfl
                    s xxh3-ksecret 80 rd64 bitxor xxh3-ksecret 88 rd64 bitxor :> bfh
                    bfh xxh64-avalanche 64 shift bfl xxh64-avalanche bitor
                ]
            } cond
        ] }
        { [ len 128 <= ] [
            len prime64-1 W* :> lo!
            0 :> hi!
            len 32 > [
                len 64 > [
                    len 96 > [
                        lo hi data 48 data len 64 - xxh3-ksecret 96 s xxh3-mix32b hi! lo!
                    ] when
                    lo hi data 32 data len 48 - xxh3-ksecret 64 s xxh3-mix32b hi! lo!
                ] when
                lo hi data 16 data len 32 - xxh3-ksecret 32 s xxh3-mix32b hi! lo!
            ] when
            lo hi data 0 data len 16 - xxh3-ksecret 0 s xxh3-mix32b hi! lo!
            lo hi W+ :> out-lo
            lo prime64-1 W* hi prime64-4 W* W+ len s W- prime64-2 W* W+ :> out-hi
            0 out-hi xxh3-avalanche W- 64 shift out-lo xxh3-avalanche bitor
        ] }
        { [ len 240 <= ] [
            len prime64-1 W* :> lo!
            0 :> hi!
            len 32 /i :> nr
            4 <iota> [| i |
                lo hi data i 32 * data i 32 * 16 + xxh3-ksecret i 32 * s xxh3-mix32b hi! lo!
            ] each
            lo xxh3-avalanche lo!
            hi xxh3-avalanche hi!
            4 nr [a..b) [| i |
                lo hi data i 32 * data i 32 * 16 + xxh3-ksecret i 4 - 32 * 3 + s xxh3-mix32b hi! lo!
            ] each
            lo hi data len 16 - data len 32 - xxh3-ksecret 103 0 s W- xxh3-mix32b hi! lo!
            lo hi W+ :> out-lo
            lo prime64-1 W* hi prime64-4 W* W+ len s W- prime64-2 W* W+ :> out-hi
            0 out-hi xxh3-avalanche W- 64 shift out-lo xxh3-avalanche bitor
        ] }
        [
            s xxh3-derive-secret :> sec
            data sec xxh3-hash-long-accs :> acc
            acc sec 11 len prime64-1 W* xxh3-merge-accs :> low64
            acc sec 117 len prime64-2 W* bitnot 64 bits xxh3-merge-accs :> high64
            high64 64 shift low64 bitor
        ]
    } cond ;

PRIVATE>

! XXH32 checksum protocol
M:: xxhash initialize-checksum-state ( checksum -- state )
    checksum seed>> 32 bits :> seed
    xxhash-state new-checksum-state
    checksum >>checksum
    seed >>seed
    seed prime32-1 w+ prime32-2 w+ >>v1
    seed prime32-2 w+ >>v2
    seed >>v3
    seed prime32-1 w- >>v4
    0 >>total-len ;

M: xxhash-state add-checksum-bytes
    xxh32-consume ;

M:: xxhash-state get-checksum ( state -- value )
    state total-len>> :> len
    len 16 >= [
        state v1>> 1 bitroll-32
        state v2>> 7 bitroll-32 w+
        state v3>> 12 bitroll-32 w+
        state v4>> 18 bitroll-32 w+
    ] [
        state seed>> prime32-5 w+
    ] if
    len w+
    state bytes>> xxh32-finish-tail ;

M: xxhash checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: xxhash checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: xxhash checksum

! XXH64 checksum protocol
M:: xxhash-64 initialize-checksum-state ( checksum -- state )
    checksum seed>> 64 bits :> seed
    xxhash-64-state new-checksum-state
    checksum >>checksum
    seed >>seed
    seed prime64-1 W+ prime64-2 W+ >>v1
    seed prime64-2 W+ >>v2
    seed >>v3
    seed prime64-1 W- >>v4
    0 >>total-len ;

M: xxhash-64-state add-checksum-bytes
    xxh64-consume ;

M:: xxhash-64-state get-checksum ( state -- value )
    state total-len>> :> len
    len 32 >= [
        state v1>> 1 bitroll-64
        state v2>> 7 bitroll-64 W+
        state v3>> 12 bitroll-64 W+
        state v4>> 18 bitroll-64 W+
        state v1>> xxh64-merge-round
        state v2>> xxh64-merge-round
        state v3>> xxh64-merge-round
        state v4>> xxh64-merge-round
    ] [
        state seed>> prime64-5 W+
    ] if
    len W+
    state bytes>> xxh64-finish-tail ;

M: xxhash-64 checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: xxhash-64 checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: xxhash-64 checksum

! XXH3-64 and XXH3-128 checksum protocol
M: xxhash3-64 checksum-bytes
    seed>> xxh3-64-bytes ;

INSTANCE: xxhash3-64 checksum

M: xxhash3-128 checksum-bytes
    seed>> xxh3-128-bytes ;

INSTANCE: xxhash3-128 checksum
