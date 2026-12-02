! Copyright (C) 2010 John Benediktsson
! See https://factorcode.org/license.txt for BSD license

USING: accessors checksums endian kernel locals math sequences ;

IN: checksums.internet

SINGLETON: internet ! RFC 1071

<PRIVATE

TUPLE: internet-state < checksum-state
    { sum integer }
    { odd? boolean }
    { odd-byte fixnum } ;

: fold-internet-sum ( sum -- sum' )
    [ dup -16 shift zero? ]
    [ [ -16 shift ] [ 0xffff bitand ] bi + ] until ; inline

:: internet-consume ( state data -- state )
    data length :> len
    len 0 > [
        state sum>> :> s!
        0 :> pos!
        state odd?>> [
            state odd-byte>> 0 data nth 8 shift bitor s + s!
            f state odd?<<
            1 pos!
        ] when
        [ pos 2 + len <= ] [
            pos data nth pos 1 + data nth 8 shift bitor s + s!
            pos 2 + pos!
        ] while
        pos len < [
            t state odd?<<
            pos data nth state odd-byte<<
        ] when
        s fold-internet-sum state sum<<
    ] when
    state ;

PRIVATE>

M: internet initialize-checksum-state
    internet-state new-checksum-state swap >>checksum
    0 >>sum f >>odd? 0 >>odd-byte ;

M: internet-state add-checksum-bytes
    internet-consume ;

M: internet-state get-checksum
    [ sum>> ] [ odd-byte>> ] [ odd?>> ] tri
    [ + ] [ drop ] if
    fold-internet-sum 0xffff bitxor 2 >le ;

M: internet checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: internet checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: internet checksum
