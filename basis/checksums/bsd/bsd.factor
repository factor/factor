! Copyright (C) 2013 John Benediktsson.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors checksums kernel math sequences ;
IN: checksums.bsd

SINGLETON: bsd

<PRIVATE

: (bsd) ( crc byte -- crc' )
    [ [ -1 shift ] [ 1 bitand 15 shift ] bi + ] dip
    + 0xffff bitand ; inline

TUPLE: bsd-state < checksum-state { value fixnum } ;

PRIVATE>

M: bsd initialize-checksum-state
    drop bsd-state new-checksum-state
    0 >>value ;

M: bsd-state add-checksum-bytes
    [ swap [ (bsd) ] reduce ] curry change-value ;

M: bsd-state get-checksum
    value>> ;

M: bsd checksum-bytes
    drop 0 [ (bsd) ] reduce ;

M: bsd checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: bsd checksum
