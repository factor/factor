! Copyright (C) 2009 Joe Groff.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.accessors alien.c-types combinators
kernel locals math ;
FROM: math => float ;
IN: math.floats.half

<PRIVATE

:: round-right-shift-even ( n amount -- q )
    n amount neg shift :> q
    n q amount shift - :> rem
    1 amount 1 - shift :> half
    rem half > rem half = q odd? and or
    [ q 1 + ] [ q ] if ; inline

PRIVATE>

:: half>bits ( float -- bits )
    float >float double>bits :> raw
    raw -48 shift 0x8000 bitand :> sign
    raw -52 shift 0x7ff bitand :> exp
    raw 0xfffffffffffff bitand :> frac
    exp 0x7ff = [
        frac zero?
        [ sign 0x7c00 bitor ]
        [ sign 0x7e00 bitor frac -42 shift bitor ] if
    ] [
        exp 1023 - :> e
        {
            { [ e -25 < ] [ sign ] }
            { [ e -14 < ] [
                frac 0x10000000000000 bitor 28 e - round-right-shift-even
                sign bitor
            ] }
            { [ e 15 <= ] [
                e 15 + 10 shift frac 42 round-right-shift-even +
                sign bitor
            ] }
            [ sign 0x7c00 bitor ]
        } cond
    ] if ;

: bits>half ( bits -- float )
    [ -15 shift 31 shift ] [
        0x7fff bitand
        dup zero? [
            dup 0x7c00 >= [ 13 shift 0x7f800000 bitor ] [
                dup 0x0400 < [
                    dup log2
                    [ nip 103 + 23 shift ]
                    [ 23 swap - shift 0x7fffff bitand ] 2bi bitor
                ] [
                    13 shift
                    112 23 shift +
                ] if
            ] if
        ] unless
    ] bi bitor bits>float ;

SYMBOL: half

<<

<c-type>
    float >>class
    float >>boxed-class
    [ alien-unsigned-2 bits>half ] >>getter
    [ [ >float half>bits ] 2dip set-alien-unsigned-2 ] >>setter
    2 >>size
    2 >>align
    2 >>align-first
    [ >float ] >>unboxer-quot
\ half typedef

>>
