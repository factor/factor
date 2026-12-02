! Copyright (C) 2026 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types byte-arrays checksums kernel
locals math math.bitwise math.order sequences sequences.private
specialized-arrays vectors ;
SPECIALIZED-ARRAY: uint
IN: checksums.blake3

<PRIVATE

CONSTANT: blake3-iv uint-array{
    0x6a09e667 0xbb67ae85 0x3c6ef372 0xa54ff53a
    0x510e527f 0x9b05688c 0x1f83d9ab 0x5be0cd19
}

CONSTANT: msg-permutation {
    2 6 3 10 7 0 4 13 1 11 12 5 9 14 15 8
}

CONSTANT: flag-chunk-start         1
CONSTANT: flag-chunk-end           2
CONSTANT: flag-parent              4
CONSTANT: flag-root                8
CONSTANT: flag-keyed-hash          16
CONSTANT: flag-derive-key-context  32
CONSTANT: flag-derive-key-material 64

: rotr32 ( x n -- y )
    [ neg shift ] [ 32 swap - shift 32 bits ] 2bi bitor ; inline

:: read-u32-le ( buf offset -- n )
    offset     buf nth-unsafe
    offset 1 + buf nth-unsafe 8 shift bitor
    offset 2 + buf nth-unsafe 16 shift bitor
    offset 3 + buf nth-unsafe 24 shift bitor ; inline

:: bytes>words-16 ( buf len -- words )
    16 <uint-array> :> w
    64 <byte-array> :> tmp
    len <iota> [| i | i buf nth-unsafe i tmp set-nth-unsafe ] each
    16 <iota> [| i | tmp i 2 shift read-u32-le i w set-nth-unsafe ] each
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

:: blake3-g ( s a b c d mx my -- )
    a s nth-unsafe b s nth-unsafe + mx + 32 bits a s set-nth-unsafe
    d s nth-unsafe a s nth-unsafe bitxor 16 rotr32 d s set-nth-unsafe
    c s nth-unsafe d s nth-unsafe + 32 bits c s set-nth-unsafe
    b s nth-unsafe c s nth-unsafe bitxor 12 rotr32 b s set-nth-unsafe
    a s nth-unsafe b s nth-unsafe + my + 32 bits a s set-nth-unsafe
    d s nth-unsafe a s nth-unsafe bitxor 8 rotr32 d s set-nth-unsafe
    c s nth-unsafe d s nth-unsafe + 32 bits c s set-nth-unsafe
    b s nth-unsafe c s nth-unsafe bitxor 7 rotr32 b s set-nth-unsafe ; inline

:: blake3-round ( s m -- )
    s 0 4  8 12  0 m nth-unsafe  1 m nth-unsafe blake3-g
    s 1 5  9 13  2 m nth-unsafe  3 m nth-unsafe blake3-g
    s 2 6 10 14  4 m nth-unsafe  5 m nth-unsafe blake3-g
    s 3 7 11 15  6 m nth-unsafe  7 m nth-unsafe blake3-g
    s 0 5 10 15  8 m nth-unsafe  9 m nth-unsafe blake3-g
    s 1 6 11 12 10 m nth-unsafe 11 m nth-unsafe blake3-g
    s 2 7  8 13 12 m nth-unsafe 13 m nth-unsafe blake3-g
    s 3 4  9 14 14 m nth-unsafe 15 m nth-unsafe blake3-g ; inline

:: permute-words ( m tmp -- )
    16 <iota> [| i |
        i msg-permutation nth-unsafe m nth-unsafe i tmp set-nth-unsafe
    ] each
    16 <iota> [| i |
        i tmp nth-unsafe i m set-nth-unsafe
    ] each ; inline

:: blake3-compress ( cv block-words counter block-len flags -- state16 )
    16 <uint-array> :> s
    block-words clone :> m
    16 <uint-array> :> tmp
    8 <iota> [| i | i cv nth-unsafe i s set-nth-unsafe ] each
    4 <iota> [| i | i blake3-iv nth-unsafe i 8 + s set-nth-unsafe ] each
    counter 32 bits 12 s set-nth-unsafe
    counter -32 shift 32 bits 13 s set-nth-unsafe
    block-len 14 s set-nth-unsafe
    flags 15 s set-nth-unsafe
    7 <iota> [| r |
        s m blake3-round
        r 6 < [ m tmp permute-words ] when
    ] each
    8 <iota> [| i |
        i s nth-unsafe i 8 + s nth-unsafe bitxor i s set-nth-unsafe
        i 8 + s nth-unsafe i cv nth-unsafe bitxor i 8 + s set-nth-unsafe
    ] each
    s ;

: first-8-words ( state16 -- cv )
    8 head ; inline

:: parent-block-words ( left-cv right-cv -- words16 )
    16 <uint-array> :> w
    8 <iota> [| i |
        i left-cv nth-unsafe i w set-nth-unsafe
        i right-cv nth-unsafe i 8 + w set-nth-unsafe
    ] each
    w ;

:: root-output-bytes ( cv block-words block-len flags out-len -- bytes )
    out-len <byte-array> :> out
    0 :> ctr!
    0 [ dup out-len < ] [
        dup :> off
        cv block-words ctr block-len flags flag-root bitor blake3-compress :> words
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
    { blocks-compressed fixnum } ;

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
    0 >>blocks-compressed ;

:: chunk-start-flag ( state -- flag )
    state blocks-compressed>> zero? flag-chunk-start 0 ? ; inline

:: finish-chunk-and-push ( state -- )
    state block>> state block-len>> bytes>words-16 :> bw
    state chunk-cv>> bw state chunk-counter>> state block-len>>
    state flags>> state chunk-start-flag bitor flag-chunk-end bitor
    blake3-compress first-8-words :> new-cv

    state chunk-counter>> 1 + :> total-chunks
    total-chunks state chunk-counter<<
    state cv-stack>> :> stack
    state key-words>> :> kw
    state flags>> flag-parent bitor :> pflags

    new-cv total-chunks
    [ dup 1 bitand zero? ] [
        [ stack pop swap parent-block-words kw swap 0 64 pflags blake3-compress first-8-words ]
        [ -1 shift ] bi*
    ] while drop
    stack push

    kw clone state chunk-cv<<
    0 state block-len<<
    0 state blocks-compressed<< ;

:: blake3-update ( state data -- state )
    data length :> len
    0 [ dup len < ] [
        dup :> off
        state blocks-compressed>> 15 = state block-len>> 64 = and [
            state finish-chunk-and-push
        ] when
        state block-len>> 64 = [
            state block>> 64 bytes>words-16 :> bw
            state chunk-cv>> bw state chunk-counter>> 64
            state flags>> state chunk-start-flag bitor
            blake3-compress first-8-words state chunk-cv<<
            state blocks-compressed>> 1 + state blocks-compressed<<
            0 state block-len<<
        ] when
        64 state block-len>> - len off - min :> take
        state block-len>> :> bpos
        state block>> :> blk
        take <iota> [| k |
            off k + data nth bpos k + blk set-nth-unsafe
        ] each
        bpos take + state block-len<<
        take +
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

    stack length <iota> reverse [| idx |
        cv bw ctr blen fl blake3-compress first-8-words :> right-cv
        idx stack nth-unsafe right-cv parent-block-words bw!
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
    [ clone ] change-block ;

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
