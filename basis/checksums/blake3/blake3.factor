! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.accessors alien.c-types alien.data
byte-arrays checksums kernel kernel.private locals math
math.bitwise math.order sequences sequences.private
specialized-arrays typed vectors ;
SPECIALIZED-ARRAY: uint
IN: checksums.blake3

<PRIVATE

CONSTANT: blake3-iv uint-array{
    0x6a09e667 0xbb67ae85 0x3c6ef372 0xa54ff53a
    0x510e527f 0x9b05688c 0x1f83d9ab 0x5be0cd19
}

CONSTANT: blake3-schedule {
    {  0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15 }
    {  2  6  3 10  7  0  4 13  1 11 12  5  9 14 15  8 }
    {  3  4 10 12 13  2  7 14  6  5  9  0 11 15  8  1 }
    { 10  7 12  9 14  3 13 15  4  0 11  2  5  8  1  6 }
    { 12 13  9 11 15 10 14  8  7  2  5  3  0  1  6  4 }
    {  9 14 11  5  8 12 15  1 13  3  0 10  2  6  4  7 }
    { 11 15  5  0  1  9  8  6 14 10  2 12  3  4  7 13 }
}

CONSTANT: flag-chunk-start         1
CONSTANT: flag-chunk-end           2
CONSTANT: flag-parent              4
CONSTANT: flag-root                8
CONSTANT: flag-keyed-hash          16
CONSTANT: flag-derive-key-context  32
CONSTANT: flag-derive-key-material 64

: rotr32 ( x n -- y )
    { fixnum fixnum } declare
    [ neg shift ] [ 32 swap - shift 32 bits ] 2bi bitor ; inline

: read-u32-le-ba ( buf offset -- n )
    { byte-array fixnum } declare
    alien.data:little-endian? [
        alien-unsigned-4
    ] [
        over over nth-unsafe
        pick pick 1 + swap nth-unsafe 8 shift bitor
        pick pick 2 + swap nth-unsafe 16 shift bitor
        -rot 3 + swap nth-unsafe 24 shift bitor
    ] if ; inline

:: load-block-ba ( m buf offset -- )
    buf offset      read-u32-le-ba  0 m set-nth-unsafe
    buf offset  4 + read-u32-le-ba  1 m set-nth-unsafe
    buf offset  8 + read-u32-le-ba  2 m set-nth-unsafe
    buf offset 12 + read-u32-le-ba  3 m set-nth-unsafe
    buf offset 16 + read-u32-le-ba  4 m set-nth-unsafe
    buf offset 20 + read-u32-le-ba  5 m set-nth-unsafe
    buf offset 24 + read-u32-le-ba  6 m set-nth-unsafe
    buf offset 28 + read-u32-le-ba  7 m set-nth-unsafe
    buf offset 32 + read-u32-le-ba  8 m set-nth-unsafe
    buf offset 36 + read-u32-le-ba  9 m set-nth-unsafe
    buf offset 40 + read-u32-le-ba 10 m set-nth-unsafe
    buf offset 44 + read-u32-le-ba 11 m set-nth-unsafe
    buf offset 48 + read-u32-le-ba 12 m set-nth-unsafe
    buf offset 52 + read-u32-le-ba 13 m set-nth-unsafe
    buf offset 56 + read-u32-le-ba 14 m set-nth-unsafe
    buf offset 60 + read-u32-le-ba 15 m set-nth-unsafe ; inline

:: bytes>words-16 ( buf len -- words )
    16 <uint-array> :> w
    64 <byte-array> :> tmp
    len <iota> [| i | i buf nth-unsafe i tmp set-nth-unsafe ] each
    w tmp 0 load-block-ba
    w ;

:: bytes>words-8 ( key -- words )
    8 <uint-array> :> w
    8 <iota> [| i |
        i 2 shift :> off
        off     key nth
        off 1 + key nth 8 shift bitor
        off 2 + key nth 16 shift bitor
        off 3 + key nth 24 shift bitor
        i w set-nth-unsafe
    ] each
    w ;

: b3-add3 ( a b c -- d )
    { fixnum fixnum fixnum } declare + + 32 bits ; inline

: b3-add2 ( a b -- c )
    { fixnum fixnum } declare + 32 bits ; inline

: b3-xor-rotr ( a b n -- c )
    { fixnum fixnum fixnum } declare [ bitxor ] dip rotr32 ; inline

:: blake3-g ( s a b c d mx my -- )
    a s nth-unsafe b s nth-unsafe mx b3-add3 :> a1
    d s nth-unsafe a1 16 b3-xor-rotr :> d1
    c s nth-unsafe d1 b3-add2 :> c1
    b s nth-unsafe c1 12 b3-xor-rotr :> b1
    a1 b1 my b3-add3 :> a2
    d1 a2 8 b3-xor-rotr :> d2
    c1 d2 b3-add2 :> c2
    b1 c2 7 b3-xor-rotr :> b2
    a2 a s set-nth-unsafe
    b2 b s set-nth-unsafe
    c2 c s set-nth-unsafe
    d2 d s set-nth-unsafe ; inline

:: blake3-round ( s m sched -- )
    s 0 4  8 12  0 sched nth-unsafe m nth-unsafe  1 sched nth-unsafe m nth-unsafe blake3-g
    s 1 5  9 13  2 sched nth-unsafe m nth-unsafe  3 sched nth-unsafe m nth-unsafe blake3-g
    s 2 6 10 14  4 sched nth-unsafe m nth-unsafe  5 sched nth-unsafe m nth-unsafe blake3-g
    s 3 7 11 15  6 sched nth-unsafe m nth-unsafe  7 sched nth-unsafe m nth-unsafe blake3-g
    s 0 5 10 15  8 sched nth-unsafe m nth-unsafe  9 sched nth-unsafe m nth-unsafe blake3-g
    s 1 6 11 12 10 sched nth-unsafe m nth-unsafe 11 sched nth-unsafe m nth-unsafe blake3-g
    s 2 7  8 13 12 sched nth-unsafe m nth-unsafe 13 sched nth-unsafe m nth-unsafe blake3-g
    s 3 4  9 14 14 sched nth-unsafe m nth-unsafe 15 sched nth-unsafe m nth-unsafe blake3-g ; inline

TYPED:: blake3-compress-in-place ( cv: uint-array m: uint-array counter: integer block-len: fixnum flags: fixnum s: uint-array -- )
    0 cv nth-unsafe 0 s set-nth-unsafe
    1 cv nth-unsafe 1 s set-nth-unsafe
    2 cv nth-unsafe 2 s set-nth-unsafe
    3 cv nth-unsafe 3 s set-nth-unsafe
    4 cv nth-unsafe 4 s set-nth-unsafe
    5 cv nth-unsafe 5 s set-nth-unsafe
    6 cv nth-unsafe 6 s set-nth-unsafe
    7 cv nth-unsafe 7 s set-nth-unsafe
    0x6a09e667  8 s set-nth-unsafe
    0xbb67ae85  9 s set-nth-unsafe
    0x3c6ef372 10 s set-nth-unsafe
    0xa54ff53a 11 s set-nth-unsafe
    counter 32 bits 12 s set-nth-unsafe
    counter -32 shift 32 bits 13 s set-nth-unsafe
    block-len 14 s set-nth-unsafe
    flags 15 s set-nth-unsafe
    s m 0 blake3-schedule nth-unsafe blake3-round
    s m 1 blake3-schedule nth-unsafe blake3-round
    s m 2 blake3-schedule nth-unsafe blake3-round
    s m 3 blake3-schedule nth-unsafe blake3-round
    s m 4 blake3-schedule nth-unsafe blake3-round
    s m 5 blake3-schedule nth-unsafe blake3-round
    s m 6 blake3-schedule nth-unsafe blake3-round ;

TYPED:: blake3-compress-cv ( cv: uint-array m: uint-array counter: integer block-len: fixnum flags: fixnum s: uint-array out-cv: uint-array -- )
    cv m counter block-len flags s blake3-compress-in-place
    0 s nth-unsafe  8 s nth-unsafe bitxor 0 out-cv set-nth-unsafe
    1 s nth-unsafe  9 s nth-unsafe bitxor 1 out-cv set-nth-unsafe
    2 s nth-unsafe 10 s nth-unsafe bitxor 2 out-cv set-nth-unsafe
    3 s nth-unsafe 11 s nth-unsafe bitxor 3 out-cv set-nth-unsafe
    4 s nth-unsafe 12 s nth-unsafe bitxor 4 out-cv set-nth-unsafe
    5 s nth-unsafe 13 s nth-unsafe bitxor 5 out-cv set-nth-unsafe
    6 s nth-unsafe 14 s nth-unsafe bitxor 6 out-cv set-nth-unsafe
    7 s nth-unsafe 15 s nth-unsafe bitxor 7 out-cv set-nth-unsafe ;

:: blake3-compress-full ( cv m counter block-len flags -- state16 )
    16 <uint-array> :> s
    cv m counter block-len flags s blake3-compress-in-place
    8 <iota> [| i |
        i s nth-unsafe i 8 + s nth-unsafe bitxor i s set-nth-unsafe
        i 8 + s nth-unsafe i cv nth-unsafe bitxor i 8 + s set-nth-unsafe
    ] each
    s ;

:: load-parent-words ( left-cv right-cv dst -- )
    0 left-cv nth-unsafe 0 dst set-nth-unsafe
    1 left-cv nth-unsafe 1 dst set-nth-unsafe
    2 left-cv nth-unsafe 2 dst set-nth-unsafe
    3 left-cv nth-unsafe 3 dst set-nth-unsafe
    4 left-cv nth-unsafe 4 dst set-nth-unsafe
    5 left-cv nth-unsafe 5 dst set-nth-unsafe
    6 left-cv nth-unsafe 6 dst set-nth-unsafe
    7 left-cv nth-unsafe 7 dst set-nth-unsafe
    0 right-cv nth-unsafe  8 dst set-nth-unsafe
    1 right-cv nth-unsafe  9 dst set-nth-unsafe
    2 right-cv nth-unsafe 10 dst set-nth-unsafe
    3 right-cv nth-unsafe 11 dst set-nth-unsafe
    4 right-cv nth-unsafe 12 dst set-nth-unsafe
    5 right-cv nth-unsafe 13 dst set-nth-unsafe
    6 right-cv nth-unsafe 14 dst set-nth-unsafe
    7 right-cv nth-unsafe 15 dst set-nth-unsafe ; inline

:: root-output-bytes ( cv block-words block-len flags out-len -- bytes )
    out-len <byte-array> :> out
    0 :> ctr!
    0 [ dup out-len < ] [
        dup :> off
        cv block-words ctr block-len flags flag-root bitor blake3-compress-full :> words
        out-len off - 64 min :> take
        take <iota> [| k |
            k -2 shift words nth-unsafe
            k 3 bitand 3 shift neg shift
            0xff bitand
            off k + out set-nth-unsafe
        ] each
        ctr 1 + ctr!
        take +
    ] while drop
    out ;

TUPLE: blake3-state < checksum-state
    { key-words uint-array }
    { flags fixnum }
    { digest-length integer }
    { cv-stack vector }
    { chunk-cv uint-array }
    { chunk-counter integer }
    { block byte-array }
    { block-len fixnum }
    { blocks-compressed fixnum }
    { scratch-s uint-array }
    { scratch-m uint-array } ;

:: <blake3-state> ( key-words flags digest-length -- state )
    blake3-state new-checksum-state
    key-words >>key-words
    flags >>flags
    digest-length >>digest-length
    V{ } clone >>cv-stack
    key-words clone >>chunk-cv
    0 >>chunk-counter
    64 <byte-array> >>block
    0 >>block-len
    0 >>blocks-compressed
    16 <uint-array> >>scratch-s
    16 <uint-array> >>scratch-m ;

:: chunk-start-flag ( state -- flag )
    state blocks-compressed>> zero? flag-chunk-start 0 ? ; inline

:: finish-chunk-and-push ( state -- )
    state scratch-s>> :> s
    state scratch-m>> :> m
    m state block>> 0 load-block-ba
    8 <uint-array> :> new-cv
    state chunk-cv>> m state chunk-counter>> 64
    state flags>> state chunk-start-flag bitor flag-chunk-end bitor
    s new-cv blake3-compress-cv

    state chunk-counter>> 1 + :> total-chunks
    total-chunks state chunk-counter<<
    state cv-stack>> :> stack
    state key-words>> :> kw
    state flags>> flag-parent bitor :> pflags

    total-chunks
    [ dup 1 bitand zero? ] [
        stack pop new-cv m load-parent-words
        kw m 0 64 pflags s new-cv blake3-compress-cv
        -1 shift
    ] while drop
    new-cv stack push

    0 kw nth-unsafe 0 state chunk-cv>> set-nth-unsafe
    1 kw nth-unsafe 1 state chunk-cv>> set-nth-unsafe
    2 kw nth-unsafe 2 state chunk-cv>> set-nth-unsafe
    3 kw nth-unsafe 3 state chunk-cv>> set-nth-unsafe
    4 kw nth-unsafe 4 state chunk-cv>> set-nth-unsafe
    5 kw nth-unsafe 5 state chunk-cv>> set-nth-unsafe
    6 kw nth-unsafe 6 state chunk-cv>> set-nth-unsafe
    7 kw nth-unsafe 7 state chunk-cv>> set-nth-unsafe
    0 state block-len<<
    0 state blocks-compressed<< ;

:: blake3-update ( state data -- state )
    data length :> len
    state scratch-s>> :> s
    state scratch-m>> :> m
    state chunk-cv>> :> cv
    state block>> :> blk
    state flags>> :> fl
    data byte-array? :> ba?
    0 [ dup len < ] [
        dup :> off
        state blocks-compressed>> 15 = state block-len>> 64 = and [
            state finish-chunk-and-push
        ] when
        state block-len>> 64 = [
            m blk 0 load-block-ba
            cv m state chunk-counter>> 64
            fl state chunk-start-flag bitor
            s cv blake3-compress-cv
            state blocks-compressed>> 1 + state blocks-compressed<<
            0 state block-len<<
        ] when
        ! Fast path: full 64-byte blocks directly from byte-array when block buffer empty
        ba? state block-len>> zero? and len off - 64 > and state blocks-compressed>> 15 < and [
            m data off load-block-ba
            cv m state chunk-counter>> 64
            fl state chunk-start-flag bitor
            s cv blake3-compress-cv
            state blocks-compressed>> 1 + state blocks-compressed<<
            64 +
        ] [
            64 state block-len>> - len off - min :> take
            state block-len>> :> bpos
            take <iota> [| k |
                off k + data nth bpos k + blk set-nth-unsafe
            ] each
            bpos take + state block-len<<
            take +
        ] if
    ] while drop
    state ;

:: blake3-finalize ( state -- bytes )
    state chunk-cv>>
    state block>> state block-len>> bytes>words-16
    state chunk-counter>>
    state block-len>>
    state flags>> state chunk-start-flag bitor flag-chunk-end bitor
    :> ( cv! bw! ctr! blen! fl! )

    state cv-stack>> :> stack
    state key-words>> :> kw
    state flags>> flag-parent bitor :> pflags
    16 <uint-array> :> s

    stack length <iota> reverse [| idx |
        8 <uint-array> :> right-cv
        cv bw ctr blen fl s right-cv blake3-compress-cv
        16 <uint-array> :> pbw
        idx stack nth-unsafe right-cv pbw load-parent-words
        pbw bw!
        kw cv!
        0 ctr!
        64 blen!
        pflags fl!
    ] each

    cv bw blen fl state digest-length>> root-output-bytes ;

: derive-context-key ( context -- words )
    blake3-iv flag-derive-key-context 32 <blake3-state>
    swap blake3-update blake3-finalize bytes>words-8 ;

MIXIN: blake3-checksum

PRIVATE>

SINGLETON: blake3

TUPLE: blake3-xof { length integer } ;
TUPLE: blake3-keyed { key byte-array } { length integer } ;
TUPLE: blake3-derive-key { context sequence } { length integer } ;

C: <blake3> blake3-xof

: <blake3-keyed-xof> ( key length -- checksum )
    [ >byte-array dup length 32 = [ "BLAKE3 key must be 32 bytes" throw ] unless ] dip
    blake3-keyed boa ;

: <blake3-keyed> ( key -- checksum )
    32 <blake3-keyed-xof> ;

: <blake3-derive-key-xof> ( context length -- checksum )
    blake3-derive-key boa ;

: <blake3-derive-key> ( context -- checksum )
    32 blake3-derive-key boa ;

INSTANCE: blake3 blake3-checksum
INSTANCE: blake3-xof blake3-checksum
INSTANCE: blake3-keyed blake3-checksum
INSTANCE: blake3-derive-key blake3-checksum

M: blake3-state clone
    call-next-method
    [ [ clone ] map ] change-cv-stack
    [ clone ] change-chunk-cv
    [ clone ] change-block
    [ clone ] change-scratch-s
    [ clone ] change-scratch-m ;

M: blake3 initialize-checksum-state
    drop blake3-iv 0 32 <blake3-state> ;

M: blake3-xof initialize-checksum-state
    length>> blake3-iv 0 rot <blake3-state> ;

M: blake3-keyed initialize-checksum-state
    [ key>> bytes>words-8 ] [ length>> ] bi
    flag-keyed-hash swap <blake3-state> ;

M: blake3-derive-key initialize-checksum-state
    [ context>> derive-context-key ] [ length>> ] bi
    flag-derive-key-material swap <blake3-state> ;

M: blake3-state add-checksum-bytes
    blake3-update ;

M: blake3-state get-checksum
    blake3-finalize ;

M: blake3-checksum checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: blake3-checksum checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: blake3-checksum checksum
