! Copyright (C) 2008 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors byte-arrays checksums kernel kernel.private
locals math math.order sequences sequences.private ;
IN: checksums.adler-32

SINGLETON: adler-32

CONSTANT: adler-32-modulus 65521

<PRIVATE

CONSTANT: adler-32-nmax 380

TUPLE: adler-32-state < checksum-state
    { s1 fixnum }
    { s2 fixnum } ;

: adler-32-ba-chunk ( s1 s2 data i end -- s1' s2' )
    { fixnum fixnum byte-array fixnum fixnum } declare
    2dup < [
        [
            [ swap nth-unsafe rot + tuck + ] 2keep
            1 +
        ] dip
        adler-32-ba-chunk
    ] [ 3drop ] if ;

:: adler-32-ba ( s1 s2 data -- s1' s2' )
    data length :> len
    s1 s2 0 [ dup len < ] [
        dup adler-32-nmax + len min :> end
        [ data ] dip end adler-32-ba-chunk
        [ adler-32-modulus mod ] bi@
        end
    ] while drop ;

: adler-32-seq-chunk ( s1 s2 data i end -- s1' s2' )
    { fixnum fixnum sequence fixnum fixnum } declare
    2dup < [
        [
            [ swap nth rot + tuck + ] 2keep
            1 +
        ] dip
        adler-32-seq-chunk
    ] [ 3drop ] if ;

:: adler-32-seq ( s1 s2 data -- s1' s2' )
    data length :> len
    s1 s2 0 [ dup len < ] [
        dup adler-32-nmax + len min :> end
        [ data ] dip end adler-32-seq-chunk
        [ adler-32-modulus mod ] bi@
        end
    ] while drop ;

: adler-32-consume ( state data -- state )
    [ dup [ s1>> ] [ s2>> ] bi ] dip
    dup byte-array? [ adler-32-ba ] [ adler-32-seq ] if
    [ >>s1 ] dip >>s2 ;

PRIVATE>

M: adler-32 initialize-checksum-state
    adler-32-state new-checksum-state swap >>checksum
    1 >>s1 0 >>s2 ;

M: adler-32-state add-checksum-bytes
    adler-32-consume ;

M: adler-32-state get-checksum
    [ s2>> 16 shift ] [ s1>> ] bi bitor ;

M: adler-32 checksum-bytes
    drop 1 0 rot
    dup byte-array? [ adler-32-ba ] [ adler-32-seq ] if
    16 shift bitor ;

M: adler-32 checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: adler-32 checksum
