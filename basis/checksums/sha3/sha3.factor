! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types byte-arrays checksums kernel
locals math math.bitwise math.order sequences sequences.private
specialized-arrays ;
SPECIALIZED-ARRAY: ulong
IN: checksums.sha3

<PRIVATE

CONSTANT: keccak-rc ulong-array{
    0x0000000000000001 0x0000000000008082
    0x800000000000808a 0x8000000080008000
    0x000000000000808b 0x0000000080000001
    0x8000000080008081 0x8000000000008009
    0x000000000000008a 0x0000000000000088
    0x0000000080008009 0x000000008000000a
    0x000000008000808b 0x800000000000008b
    0x8000000000008089 0x8000000000008003
    0x8000000000008002 0x8000000000000080
    0x000000000000800a 0x800000008000000a
    0x8000000080008081 0x8000000000008080
    0x0000000080000001 0x8000000080008008
}

CONSTANT: keccak-pi {
    10 7 11 17 18 3 5 16 8 21 24 4
    15 23 19 13 12 2 20 14 22 9 6 1
}

CONSTANT: keccak-rho {
    1 3 6 10 15 21 28 36 45 55 2 14
    27 41 56 8 25 43 62 18 39 61 20 44
}

: rotl64 ( x n -- y )
    [ shift 64 bits ] [ 64 - shift ] 2bi bitor ; inline

:: keccak-theta ( A C -- )
    5 <iota> [| x |
        x A nth-unsafe
        x 5 + A nth-unsafe bitxor
        x 10 + A nth-unsafe bitxor
        x 15 + A nth-unsafe bitxor
        x 20 + A nth-unsafe bitxor
        x C set-nth-unsafe
    ] each
    5 <iota> [| x |
        x 4 + 5 mod C nth-unsafe
        x 1 + 5 mod C nth-unsafe 1 rotl64 bitxor :> d
        5 <iota> [| row |
            x row 5 * + :> idx
            idx A nth-unsafe d bitxor idx A set-nth-unsafe
        ] each
    ] each ; inline

:: keccak-rho-pi ( A -- )
    1 A nth-unsafe
    24 <iota> [| i |
        i keccak-pi nth-unsafe :> j
        j A nth-unsafe swap
        i keccak-rho nth-unsafe rotl64
        j A set-nth-unsafe
    ] each drop ; inline

:: keccak-chi ( A C -- )
    5 <iota> [| row |
        row 5 * :> base
        5 <iota> [| x |
            base x + A nth-unsafe x C set-nth-unsafe
        ] each
        5 <iota> [| x |
            x C nth-unsafe
            x 1 + 5 mod C nth-unsafe bitnot 64 bits
            x 2 + 5 mod C nth-unsafe bitand
            bitxor
            base x + A set-nth-unsafe
        ] each
    ] each ; inline

:: keccak-f1600 ( A C -- )
    24 <iota> [| r |
        A C keccak-theta
        A keccak-rho-pi
        A C keccak-chi
        0 A nth-unsafe r keccak-rc nth-unsafe bitxor 0 A set-nth-unsafe
    ] each ;

:: read-u64-le ( buf offset -- n )
    offset     buf nth-unsafe
    offset 1 + buf nth-unsafe 8 shift bitor
    offset 2 + buf nth-unsafe 16 shift bitor
    offset 3 + buf nth-unsafe 24 shift bitor
    offset 4 + buf nth-unsafe 32 shift bitor
    offset 5 + buf nth-unsafe 40 shift bitor
    offset 6 + buf nth-unsafe 48 shift bitor
    offset 7 + buf nth-unsafe 56 shift bitor ; inline

:: xor-block ( A buf offset rate -- )
    rate -3 shift <iota> [| i |
        i A nth-unsafe
        buf offset i 3 shift + read-u64-le
        bitxor
        i A set-nth-unsafe
    ] each ; inline

TUPLE: sha3-state < checksum-state
    { A ulong-array }
    { C ulong-array }
    { buf byte-array }
    { pos fixnum }
    { block-size fixnum }
    { domain fixnum }
    { digest-length integer } ;

:: <sha3-state> ( rate domain digest-length -- state )
    sha3-state new-checksum-state
    25 <ulong-array> >>A
    5 <ulong-array> >>C
    rate <byte-array> >>buf
    0 >>pos
    rate >>block-size
    domain >>domain
    digest-length >>digest-length ; inline

:: absorb-bytes ( state data -- state )
    state A>> :> A
    state C>> :> C
    state buf>> :> buf
    state block-size>> :> rate
    data length :> len
    state pos>> :> pos

    pos len + rate < [
        len <iota> [| k |
            k data nth pos k + buf set-nth-unsafe
        ] each
        pos len + state pos<<
    ] [
        pos 0 > [
            rate pos - :> need
            need <iota> [| k |
                k data nth pos k + buf set-nth-unsafe
            ] each
            A buf 0 rate xor-block
            A C keccak-f1600
            need
        ] [ 0 ] if
        [ dup rate + len <= ] [
            data byte-array? [
                dup [ A data ] dip rate xor-block
            ] [
                dup [| off |
                    rate <iota> [| k |
                        off k + data nth k buf set-nth-unsafe
                    ] each
                ] call
                A buf 0 rate xor-block
            ] if
            A C keccak-f1600
            rate +
        ] while
        len over - :> rem
        [| off |
            rem <iota> [| k |
                off k + data nth k buf set-nth-unsafe
            ] each
        ] call
        rem state pos<<
    ] if
    state ;

:: squeeze-bytes ( A C rate out-len -- bytes )
    out-len <byte-array> :> out
    0 [ dup out-len < ] [
        dup :> produced
        out-len produced - rate min :> chunk
        chunk <iota> [| k |
            k -3 shift A nth-unsafe
            k 7 bitand 3 shift neg shift
            0xff bitand
            produced k + out set-nth-unsafe
        ] each
        chunk +
        dup out-len < [ A C keccak-f1600 ] when
    ] while drop
    out ;

:: finalize-sha3 ( state -- bytes )
    state A>> clone :> A
    5 <ulong-array> :> C
    state block-size>> :> rate
    state pos>> :> pos
    rate <byte-array> :> block
    pos <iota> [| k |
        k state buf>> nth-unsafe k block set-nth-unsafe
    ] each
    pos block nth-unsafe state domain>> bitxor pos block set-nth-unsafe
    rate 1 - block nth-unsafe 0x80 bitxor rate 1 - block set-nth-unsafe
    A block 0 rate xor-block
    A C keccak-f1600
    A C rate state digest-length>> squeeze-bytes ;

MIXIN: sha3-checksum

PRIVATE>

SINGLETON: sha3-224
SINGLETON: sha3-256
SINGLETON: sha3-384
SINGLETON: sha3-512

TUPLE: shake-128 { length integer } ;
TUPLE: shake-256 { length integer } ;

C: <shake-128> shake-128
C: <shake-256> shake-256

INSTANCE: sha3-224 sha3-checksum
INSTANCE: sha3-256 sha3-checksum
INSTANCE: sha3-384 sha3-checksum
INSTANCE: sha3-512 sha3-checksum
INSTANCE: shake-128 sha3-checksum
INSTANCE: shake-256 sha3-checksum

M: sha3-state clone
    call-next-method
    [ clone ] change-A
    [ clone ] change-C
    [ clone ] change-buf ;

M: sha3-224 initialize-checksum-state drop 144 0x06 28 <sha3-state> ;
M: sha3-256 initialize-checksum-state drop 136 0x06 32 <sha3-state> ;
M: sha3-384 initialize-checksum-state drop 104 0x06 48 <sha3-state> ;
M: sha3-512 initialize-checksum-state drop  72 0x06 64 <sha3-state> ;

M: shake-128 initialize-checksum-state length>> 168 0x1f rot <sha3-state> ;
M: shake-256 initialize-checksum-state length>> 136 0x1f rot <sha3-state> ;

M: sha3-state add-checksum-bytes
    absorb-bytes ;

M: sha3-state get-checksum
    finalize-sha3 ;

M: sha3-checksum checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: sha3-checksum checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: sha3-checksum checksum
