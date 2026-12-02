! Copyright (C) 2010 John Benediktsson
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.accessors alien.data byte-arrays checksums
endian kernel kernel.private locals math math.order sequences
sequences.private ;

IN: checksums.internet

SINGLETON: internet ! RFC 1071

<PRIVATE

TUPLE: internet-state < checksum-state
    { sum fixnum }
    { odd? boolean }
    { odd-byte fixnum } ;

: fold-internet-sum ( sum -- sum' )
    { fixnum } declare
    [ dup -16 shift zero? ]
    [ [ -16 shift ] [ 0xffff bitand ] bi + ] until ; inline

: internet-ba-loop ( sum data i end -- sum' )
    { fixnum byte-array fixnum fixnum } declare
    2dup < [
        [ [ alien-unsigned-2 + ] 2keep 2 + ] dip
        internet-ba-loop
    ] [ 3drop ] if ;

:: internet-ba-chunks ( sum data pos end -- sum' )
    sum pos [ dup end < ] [
        dup 8192 + end min :> chunk-end
        [ data ] dip chunk-end internet-ba-loop fold-internet-sum
        chunk-end
    ] while drop ;

: internet-seq-loop ( sum data i end -- sum' )
    { fixnum sequence fixnum fixnum } declare
    2dup < [
        [
            [
                swap [ nth ] [ [ 1 + ] dip nth 8 shift ] 2bi bitor +
            ] 2keep 2 +
        ] dip
        internet-seq-loop
    ] [ 3drop ] if ;

:: internet-consume ( state data -- state )
    data length :> len
    len 0 > [
        state sum>>
        state odd?>> [
            state odd-byte>> 0 data nth 8 shift bitor +
            f state odd?<<
            1
        ] [ 0 ] if :> ( s0 pos0 )
        len pos0 - dup 1 bitand - pos0 + :> end
        data byte-array? alien.data:little-endian? and [
            s0 data pos0 end internet-ba-chunks
        ] [
            s0 data pos0 end internet-seq-loop fold-internet-sum
        ] if
        state sum<<
        end len < [
            t state odd?<<
            end data nth state odd-byte<<
        ] when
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
