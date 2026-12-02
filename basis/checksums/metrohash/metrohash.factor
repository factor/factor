! Copyright (C) 2018 John Benediktsson.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.accessors alien.data byte-arrays checksums
kernel locals math math.bitwise math.order sequences ;
IN: checksums.metrohash

TUPLE: metrohash-64 seed ;
C: <metrohash-64> metrohash-64

TUPLE: metrohash-128 seed ;
C: <metrohash-128> metrohash-128

<PRIVATE

:: rd16 ( bytes offset -- n )
    bytes byte-array? alien.data:little-endian? and [
        bytes offset alien-unsigned-2
    ] [
        offset     bytes nth
        offset 1 + bytes nth 8 shift bitor
    ] if ; inline

:: rd32 ( bytes offset -- n )
    bytes byte-array? alien.data:little-endian? and [
        bytes offset alien-unsigned-4
    ] [
        offset     bytes nth
        offset 1 + bytes nth 8 shift bitor
        offset 2 + bytes nth 16 shift bitor
        offset 3 + bytes nth 24 shift bitor
    ] if ; inline

:: rd64 ( bytes offset -- n )
    bytes byte-array? alien.data:little-endian? and [
        bytes offset alien-unsigned-8
    ] [
        bytes offset rd32
        bytes offset 4 + rd32 32 shift bitor
    ] if ; inline

! MetroHash64 constants
CONSTANT: m64-k0 0xD6D018F5
CONSTANT: m64-k1 0xA2AA033B
CONSTANT: m64-k2 0x62992FC1
CONSTANT: m64-k3 0x30BC5B29

TUPLE: metrohash-64-state < checksum-state
    h v0 v1 v2 v3 total-len ;

:: m64-process-block ( state seq offset -- )
    state v0>> :> v0!
    state v1>> :> v1!
    state v2>> :> v2!
    state v3>> :> v3!
    seq offset      rd64 m64-k0 W* v0 W+ -29 bitroll-64 v2 W+ v0!
    seq offset 8 +  rd64 m64-k1 W* v1 W+ -29 bitroll-64 v3 W+ v1!
    seq offset 16 + rd64 m64-k2 W* v2 W+ -29 bitroll-64 v0 W+ v2!
    seq offset 24 + rd64 m64-k3 W* v3 W+ -29 bitroll-64 v1 W+ v3!
    v0 state v0<<
    v1 state v1<<
    v2 state v2<<
    v3 state v3<< ; inline

:: m64-blocks-ba ( v0 v1 v2 v3 data pos end -- v0' v1' v2' v3' )
    v0 v1 v2 v3 pos [ dup end < ] [
        dup :> off
        [
            :> ( a b c d )
            data off      alien-unsigned-8 m64-k0 W* a W+ -29 bitroll-64 c W+ :> a'
            data off 8 +  alien-unsigned-8 m64-k1 W* b W+ -29 bitroll-64 d W+ :> b'
            data off 16 + alien-unsigned-8 m64-k2 W* c W+ -29 bitroll-64 a' W+ :> c'
            data off 24 + alien-unsigned-8 m64-k3 W* d W+ -29 bitroll-64 b' W+ :> d'
            a' b' c' d'
        ] dip
        32 +
    ] while drop ;

:: m64-consume ( state data -- state )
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
                state buf 0 m64-process-block
                buf delete-all
            ] when
        ] when
        len pos - dup 32 mod - pos + :> end
        end pos > [
            data byte-array? alien.data:little-endian? and [
                state v0>> state v1>> state v2>> state v3>>
                data pos end m64-blocks-ba
                state v3<< state v2<< state v1<< state v0<<
                end pos!
            ] [
                [ pos end < ] [
                    state data pos m64-process-block
                    pos 32 + pos!
                ] while
            ] if
        ] when
        pos len < [
            pos len data <slice> buf push-all
        ] when
    ] when
    state ;

! MetroHash128 constants
CONSTANT: m128-k0 0xC83A91E1
CONSTANT: m128-k1 0x8648DBDB
CONSTANT: m128-k2 0x7BDEC03B
CONSTANT: m128-k3 0x2F5870A5

TUPLE: metrohash-128-state < checksum-state
    v0 v1 v2 v3 total-len ;

:: m128-process-block ( state seq offset -- )
    state v0>> :> v0!
    state v1>> :> v1!
    state v2>> :> v2!
    state v3>> :> v3!
    seq offset      rd64 m128-k0 W* v0 W+ -29 bitroll-64 v2 W+ v0!
    seq offset 8 +  rd64 m128-k1 W* v1 W+ -29 bitroll-64 v3 W+ v1!
    seq offset 16 + rd64 m128-k2 W* v2 W+ -29 bitroll-64 v0 W+ v2!
    seq offset 24 + rd64 m128-k3 W* v3 W+ -29 bitroll-64 v1 W+ v3!
    v0 state v0<<
    v1 state v1<<
    v2 state v2<<
    v3 state v3<< ; inline

:: m128-consume ( state data -- state )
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
                state buf 0 m128-process-block
                buf delete-all
            ] when
        ] when
        [ pos 32 + len <= ] [
            state data pos m128-process-block
            pos 32 + pos!
        ] while
        pos len < [
            pos len data <slice> buf push-all
        ] when
    ] when
    state ;

PRIVATE>

! MetroHash64 streaming protocol
M:: metrohash-64 initialize-checksum-state ( checksum -- state )
    checksum seed>> m64-k2 W+ m64-k0 W* :> h
    metrohash-64-state new-checksum-state
    checksum >>checksum
    h >>h h >>v0 h >>v1 h >>v2 h >>v3
    0 >>total-len ;

M: metrohash-64-state add-checksum-bytes
    m64-consume ;

M:: metrohash-64-state get-checksum ( state -- value )
    state h>> :> h
    state v0>> :> v0!
    state v1>> :> v1!
    state v2>> :> v2!
    state v3>> :> v3!
    state total-len>> 32 >= [
        v0 v3 W+ m64-k0 W* v1 W+ -37 bitroll-64 m64-k1 W* v2 bitxor v2!
        v1 v2 W+ m64-k1 W* v0 W+ -37 bitroll-64 m64-k0 W* v3 bitxor v3!
        v0 v2 W+ m64-k0 W* v3 W+ -37 bitroll-64 m64-k1 W* v0 bitxor v0!
        v1 v3 W+ m64-k1 W* v2 W+ -37 bitroll-64 m64-k0 W* v1 bitxor v1!
        v0 v1 bitxor h W+ v0!
    ] when
    state bytes>> :> tail
    tail length :> tlen
    0 :> pos!
    tlen pos - 16 >= [
        tail pos rd64 m64-k2 W* v0 W+ -29 bitroll-64 m64-k3 W* v1!
        tail pos 8 + rd64 m64-k2 W* v0 W+ -29 bitroll-64 m64-k3 W* v2!
        v1 m64-k0 W* -21 bitroll-64 v2 W+ v1 bitxor v1!
        v2 m64-k3 W* -21 bitroll-64 v1 W+ v2 bitxor v2!
        v2 v0 W+ v0!
        pos 16 + pos!
    ] when
    tlen pos - 8 >= [
        tail pos rd64 m64-k3 W* v0 W+ v0!
        v0 -55 bitroll-64 m64-k1 W* v0 bitxor v0!
        pos 8 + pos!
    ] when
    tlen pos - 4 >= [
        tail pos rd32 m64-k3 W* v0 W+ v0!
        v0 -26 bitroll-64 m64-k1 W* v0 bitxor v0!
        pos 4 + pos!
    ] when
    tlen pos - 2 >= [
        tail pos rd16 m64-k3 W* v0 W+ v0!
        v0 -48 bitroll-64 m64-k1 W* v0 bitxor v0!
        pos 2 + pos!
    ] when
    tlen pos - 1 >= [
        pos tail nth m64-k3 W* v0 W+ v0!
        v0 -37 bitroll-64 m64-k1 W* v0 bitxor v0!
    ] when
    v0 -28 bitroll-64 v0 bitxor v0!
    v0 m64-k0 W* v0!
    v0 -29 bitroll-64 v0 bitxor ;

M: metrohash-64 checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: metrohash-64 checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: metrohash-64 checksum

! MetroHash128 streaming protocol
M:: metrohash-128 initialize-checksum-state ( checksum -- state )
    checksum seed>> :> seed
    metrohash-128-state new-checksum-state
    checksum >>checksum
    seed m128-k0 W- m128-k3 W* >>v0
    seed m128-k1 W+ m128-k2 W* >>v1
    seed m128-k0 W+ m128-k2 W* >>v2
    seed m128-k1 W- m128-k3 W* >>v3
    0 >>total-len ;

M: metrohash-128-state add-checksum-bytes
    m128-consume ;

M:: metrohash-128-state get-checksum ( state -- value )
    state v0>> :> v0!
    state v1>> :> v1!
    state v2>> :> v2!
    state v3>> :> v3!
    state total-len>> 32 >= [
        v0 v3 W+ m128-k0 W* v1 W+ -21 bitroll-64 m128-k1 W* v2 bitxor v2!
        v1 v2 W+ m128-k1 W* v0 W+ -21 bitroll-64 m128-k0 W* v3 bitxor v3!
        v0 v2 W+ m128-k0 W* v3 W+ -21 bitroll-64 m128-k1 W* v0 bitxor v0!
        v1 v3 W+ m128-k1 W* v2 W+ -21 bitroll-64 m128-k0 W* v1 bitxor v1!
    ] when
    state bytes>> :> tail
    tail length :> tlen
    0 :> pos!
    tlen pos - 16 >= [
        tail pos rd64 m128-k2 W* v0 W+ -33 bitroll-64 m128-k3 W* v0!
        tail pos 8 + rd64 m128-k2 W* v1 W+ -33 bitroll-64 m128-k3 W* v1!
        v0 m128-k2 W* v1 W+ -45 bitroll-64 m128-k1 W* v0 bitxor v0!
        v1 m128-k3 W* v0 W+ -45 bitroll-64 m128-k0 W* v1 bitxor v1!
        pos 16 + pos!
    ] when
    tlen pos - 8 >= [
        tail pos rd64 m128-k2 W* v0 W+ -33 bitroll-64 m128-k3 W* v0!
        v0 m128-k2 W* v1 W+ -27 bitroll-64 m128-k1 W* v0 bitxor v0!
        pos 8 + pos!
    ] when
    tlen pos - 4 >= [
        tail pos rd32 m128-k2 W* v1 W+ -33 bitroll-64 m128-k3 W* v1!
        v1 m128-k3 W* v0 W+ -46 bitroll-64 m128-k0 W* v1 bitxor v1!
        pos 4 + pos!
    ] when
    tlen pos - 2 >= [
        tail pos rd16 m128-k2 W* v0 W+ -33 bitroll-64 m128-k3 W* v0!
        v0 m128-k2 W* v1 W+ -22 bitroll-64 m128-k1 W* v0 bitxor v0!
        pos 2 + pos!
    ] when
    tlen pos - 1 >= [
        pos tail nth m128-k2 W* v1 W+ -33 bitroll-64 m128-k3 W* v1!
        v1 m128-k3 W* v0 W+ -58 bitroll-64 m128-k0 W* v1 bitxor v1!
    ] when
    v0 m128-k0 W* v1 W+ -13 bitroll-64 v0 W+ v0!
    v1 m128-k1 W* v0 W+ -37 bitroll-64 v1 W+ v1!
    v0 m128-k2 W* v1 W+ -13 bitroll-64 v0 W+ v0!
    v1 m128-k3 W* v0 W+ -37 bitroll-64 v1 W+ v1!
    v0 64 shift v1 + ;

M: metrohash-128 checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: metrohash-128 checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: metrohash-128 checksum
