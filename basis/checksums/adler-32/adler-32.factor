! Copyright (C) 2008 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors checksums kernel locals math math.order
sequences ;
IN: checksums.adler-32

SINGLETON: adler-32

CONSTANT: adler-32-modulus 65521

<PRIVATE

CONSTANT: adler-32-nmax 380

TUPLE: adler-32-state < checksum-state
    { s1 fixnum }
    { s2 fixnum } ;

:: adler-32-chunk ( s1 s2 data start end -- s1' s2' )
    s1 :> a!
    s2 :> b!
    start :> i!
    [ i end < ] [
        a i data nth + a!
        b a + b!
        i 1 + i!
    ] while
    a adler-32-modulus mod
    b adler-32-modulus mod ;

:: adler-32-consume ( state data -- state )
    data length :> len
    state s1>> :> s1!
    state s2>> :> s2!
    0 :> pos!
    [ pos len < ] [
        pos adler-32-nmax + len min :> end
        s1 s2 data pos end adler-32-chunk s2! s1!
        end pos!
    ] while
    s1 state s1<<
    s2 state s2<<
    state ;

PRIVATE>

M: adler-32 initialize-checksum-state
    adler-32-state new-checksum-state swap >>checksum
    1 >>s1 0 >>s2 ;

M: adler-32-state add-checksum-bytes
    adler-32-consume ;

M: adler-32-state get-checksum
    [ s2>> 16 shift ] [ s1>> ] bi bitor ;

M: adler-32 checksum-bytes
    [ swap add-checksum-bytes get-checksum ] with-checksum-state ;

M: adler-32 checksum-stream
    [ swap add-checksum-stream get-checksum ] with-checksum-state ;

INSTANCE: adler-32 checksum
