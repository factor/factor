USING: compiler.cfg.debugger compiler.cfg.instructions
compiler.cfg.linearization compiler.units compiler.test kernel
kernel.private locals memory math math.private tools.test
math.floats.private math.order fry specialized-arrays sequences
math.functions layouts literals ;
QUALIFIED-WITH: alien.c-types c
SPECIALIZED-ARRAY: c:float
SPECIALIZED-ARRAY: c:double
IN: compiler.tests.float

{ 3.0 1 2 3 } [ 1.0 2.0 [ float+ 1 2 3 ] compile-call ] unit-test

{ $[ float type-number ] } [ 1.0 [ 2.0 float+ tag ] compile-call ] unit-test

{ 3.0 } [ 1.0 [ 2.0 float+ ] compile-call ] unit-test
{ 3.0 } [ 1.0 [ 2.0 swap float+ ] compile-call ] unit-test
{ 3.0 } [ 1.0 2.0 [ float+ ] compile-call ] unit-test
{ 3.0 } [ 1.0 2.0 [ swap float+ ] compile-call ] unit-test

{ -1.0 } [ 1.0 [ 2.0 float- ] compile-call ] unit-test
{ 1.0 } [ 1.0 [ 2.0 swap float- ] compile-call ] unit-test
{ -1.0 } [ 1.0 2.0 [ float- ] compile-call ] unit-test
{ 1.0 } [ 1.0 2.0 [ swap float- ] compile-call ] unit-test

{ 6.0 } [ 3.0 [ 2.0 float* ] compile-call ] unit-test
{ 6.0 } [ 3.0 [ 2.0 swap float* ] compile-call ] unit-test
{ 6.0 } [ 3.0 2.0 [ float* ] compile-call ] unit-test
{ 6.0 } [ 3.0 2.0 [ swap float* ] compile-call ] unit-test

{ 0.5 } [ 1.0 [ 2.0 float/f ] compile-call ] unit-test
{ 2.0 } [ 1.0 [ 2.0 swap float/f ] compile-call ] unit-test
{ 0.5 } [ 1.0 2.0 [ float/f ] compile-call ] unit-test
{ 2.0 } [ 1.0 2.0 [ swap float/f ] compile-call ] unit-test

{ t } [ 1.0 2.0 [ float< ] compile-call ] unit-test
{ t } [ 1.0 [ 2.0 float< ] compile-call ] unit-test
{ f } [ 1.0 [ 2.0 swap float< ] compile-call ] unit-test
{ f } [ 1.0 1.0 [ float< ] compile-call ] unit-test
{ f } [ 1.0 [ 1.0 float< ] compile-call ] unit-test
{ f } [ 1.0 [ 1.0 swap float< ] compile-call ] unit-test
{ f } [ 3.0 1.0 [ float< ] compile-call ] unit-test
{ f } [ 3.0 [ 1.0 float< ] compile-call ] unit-test
{ t } [ 3.0 [ 1.0 swap float< ] compile-call ] unit-test

{ t } [ 1.0 2.0 [ float<= ] compile-call ] unit-test
{ t } [ 1.0 [ 2.0 float<= ] compile-call ] unit-test
{ f } [ 1.0 [ 2.0 swap float<= ] compile-call ] unit-test
{ t } [ 1.0 1.0 [ float<= ] compile-call ] unit-test
{ t } [ 1.0 [ 1.0 float<= ] compile-call ] unit-test
{ t } [ 1.0 [ 1.0 swap float<= ] compile-call ] unit-test
{ f } [ 3.0 1.0 [ float<= ] compile-call ] unit-test
{ f } [ 3.0 [ 1.0 float<= ] compile-call ] unit-test
{ t } [ 3.0 [ 1.0 swap float<= ] compile-call ] unit-test

{ f } [ 1.0 2.0 [ float> ] compile-call ] unit-test
{ f } [ 1.0 [ 2.0 float> ] compile-call ] unit-test
{ t } [ 1.0 [ 2.0 swap float> ] compile-call ] unit-test
{ f } [ 1.0 1.0 [ float> ] compile-call ] unit-test
{ f } [ 1.0 [ 1.0 float> ] compile-call ] unit-test
{ f } [ 1.0 [ 1.0 swap float> ] compile-call ] unit-test
{ t } [ 3.0 1.0 [ float> ] compile-call ] unit-test
{ t } [ 3.0 [ 1.0 float> ] compile-call ] unit-test
{ f } [ 3.0 [ 1.0 swap float> ] compile-call ] unit-test

{ f } [ 1.0 2.0 [ float>= ] compile-call ] unit-test
{ f } [ 1.0 [ 2.0 float>= ] compile-call ] unit-test
{ t } [ 1.0 [ 2.0 swap float>= ] compile-call ] unit-test
{ t } [ 1.0 1.0 [ float>= ] compile-call ] unit-test
{ t } [ 1.0 [ 1.0 float>= ] compile-call ] unit-test
{ t } [ 1.0 [ 1.0 swap float>= ] compile-call ] unit-test
{ t } [ 3.0 1.0 [ float>= ] compile-call ] unit-test
{ t } [ 3.0 [ 1.0 float>= ] compile-call ] unit-test
{ f } [ 3.0 [ 1.0 swap float>= ] compile-call ] unit-test

{ f } [ 1.0 2.0 [ float= ] compile-call ] unit-test
{ t } [ 1.0 1.0 [ float= ] compile-call ] unit-test
{ f } [ 1.0 [ 2.0 float= ] compile-call ] unit-test
{ t } [ 1.0 [ 1.0 float= ] compile-call ] unit-test
{ f } [ 1.0 [ 2.0 swap float= ] compile-call ] unit-test
{ t } [ 1.0 [ 1.0 swap float= ] compile-call ] unit-test

{ t } [ 0.0 [ dup 0.0 float= swap -0.0 float= or ] compile-call ] unit-test
{ t } [ -0.0 [ dup 0.0 float= swap -0.0 float= or ] compile-call ] unit-test
{ f } [ 3.0 [ dup 0.0 float= swap -0.0 float= or ] compile-call ] unit-test

{ 313.0 } [ 313 [ fixnum>float ] compile-call ] unit-test
{ -313 } [ -313.5 [ float>fixnum ] compile-call ] unit-test
{ 313 } [ 313.5 [ float>fixnum ] compile-call ] unit-test
{ 315 315.0 } [ 313 [ 2 fixnum+fast dup fixnum>float ] compile-call ] unit-test

! Compiled float>fixnum / >fixnum must match the VM primitive at bounds,
! neighboring representable doubles, infinities, signed zeros, and NaNs,
! including when the result is consumed as an untagged integer.
{ t } [
    {
        -1/0.
        $[ most-negative-fixnum >float prev-float ]
        $[ most-negative-fixnum >float ]
        $[ most-negative-fixnum >float next-float ]
        -313.5 -0.0 0.0 313.5
        $[ most-positive-fixnum 1 + >float prev-float ]
        $[ most-positive-fixnum 1 + >float ]
        $[ most-positive-fixnum 1 + >float next-float ]
        1/0.
        0/0.
        $[ 0xfff8000000000001 bits>double ]
    } [| x |
        x float>fixnum :> expected
        x [ float>fixnum ] compile-call expected =
        x [ { float } declare >fixnum ] compile-call expected = and
    ] all?
] unit-test

! Untagged consumer (int-rep) must still clamp rather than wrapping high bits.
{ $[ most-positive-fixnum 1 - ] } [
    1/0. [ float>fixnum 1 fixnum-fast ] compile-call
] unit-test

{ $[ most-negative-fixnum 1 + ] } [
    -1/0. [ float>fixnum 1 fixnum+fast ] compile-call
] unit-test

{ $[ most-positive-fixnum 1 - ] } [
    most-positive-fixnum 1 + >float [ float>fixnum 1 fixnum-fast ] compile-call
] unit-test

{ 1 } [
    0/0. [ float>fixnum 1 fixnum+fast ] compile-call
] unit-test

! Interval propagation must not fold >= +inf / <= -inf to 0.
{ $[ most-positive-fixnum ] } [
    1/0. [ dup 1/0. float>= [ float>fixnum ] [ drop -99 ] if ] compile-call
] unit-test

{ $[ most-negative-fixnum ] } [
    -1/0. [ dup -1/0. float<= [ float>fixnum ] [ drop -99 ] if ] compile-call
] unit-test

! Proven in-range non-NaN floats still use the unchecked ##float>integer conversion.
: bounded-float>fixnum ( x -- n )
    { float } declare dup 0.0 >= [ dup 100.0 <= [ >fixnum ] [ drop 0 ] if ] [ drop 0 ] if ;

{ 42 } [ 42.7 bounded-float>fixnum ] unit-test
{ 1 0 } [
    \ bounded-float>fixnum test-regs first cfg>insns
    [ [ ##float>integer? ] count ]
    [ [ ##float>fixnum? ] count ] bi
] unit-test

{ t } [ 0/0. 0/0. [ float-unordered? ] compile-call ] unit-test
{ t } [ 0/0. 1.0 [ float-unordered? ] compile-call ] unit-test
{ t } [ 1.0 0/0. [ float-unordered? ] compile-call ] unit-test
{ f } [ 3.0 1.0 [ float-unordered? ] compile-call ] unit-test
{ f } [ 1.0 3.0 [ float-unordered? ] compile-call ] unit-test

{ 1 } [ 0/0. 0/0. [ float-unordered? [ 1 ] [ 2 ] if ] compile-call ] unit-test
{ 1 } [ 0/0. 1.0 [ float-unordered? [ 1 ] [ 2 ] if ] compile-call ] unit-test
{ 1 } [ 1.0 0/0. [ float-unordered? [ 1 ] [ 2 ] if ] compile-call ] unit-test
{ 2 } [ 3.0 1.0 [ float-unordered? [ 1 ] [ 2 ] if ] compile-call ] unit-test
{ 2 } [ 1.0 3.0 [ float-unordered? [ 1 ] [ 2 ] if ] compile-call ] unit-test

: two-floats ( a b -- a b ) { float float } declare ; inline

{ -11.3 } [ -11.3 17.5 [ two-floats min ] compile-call ] unit-test
{ -11.3 } [ 17.5 -11.3 [ two-floats min ] compile-call ] unit-test
{ 17.5 } [ -11.3 17.5 [ two-floats max ] compile-call ] unit-test
{ 17.5 } [ 17.5 -11.3 [ two-floats max ] compile-call ] unit-test

! Compiled float min/max must match float-min/float-max (second operand on ties/NaN),
! preserving signed zeros and distinct NaN payloads.
{ t } [
    [let
        {
            -1/0. -11.3 -0.0 0.0 1.0 17.5 1/0.
            $[ 0x7ff8000000000001 bits>double ]
            $[ 0x7ff8000000000002 bits>double ]
            $[ 0xfff8000000000003 bits>double ]
        } :> xs
        xs [| a |
            xs [| b |
                a b [ two-floats min ] compile-call double>bits
                a b float-min double>bits =
            ] all?
        ] all?
    ]
] unit-test

{ t } [
    [let
        {
            -1/0. -11.3 -0.0 0.0 1.0 17.5 1/0.
            $[ 0x7ff8000000000001 bits>double ]
            $[ 0x7ff8000000000002 bits>double ]
            $[ 0xfff8000000000003 bits>double ]
        } :> xs
        xs [| a |
            xs [| b |
                a b [ two-floats max ] compile-call double>bits
                a b float-max double>bits =
            ] all?
        ] all?
    ]
] unit-test

! Also verify register-aliasing forms (e.g. dup min / swap min) preserve bit-exact semantics.
{ $[ 0x7ff8000000000002 ] } [
    0x7ff8000000000001 bits>double 0x7ff8000000000002 bits>double
    [ two-floats min ] compile-call double>bits
] unit-test

{ $[ 0x7ff8000000000001 ] } [
    0x7ff8000000000001 bits>double 0x7ff8000000000002 bits>double
    [ two-floats swap min ] compile-call double>bits
] unit-test

{ $[ 0.0 double>bits ] } [
    -0.0 0.0 [ two-floats min ] compile-call double>bits
] unit-test

{ $[ -0.0 double>bits ] } [
    0.0 -0.0 [ two-floats max ] compile-call double>bits
] unit-test

! Test loops
{ 30.0 } [
    float-array{ 1 2 3 4 } float-array{ 1 2 3 4 }
    [ { float-array float-array } declare [ * ] [ + ] 2map-reduce ] compile-call
] unit-test

{ 30.0 } [
    float-array{ 1 2 3 4 }
    [ { float-array } declare dup [ * ] [ + ] 2map-reduce ] compile-call
] unit-test

{ 30.0 } [
    float-array{ 1 2 3 4 }
    [ { float-array } declare [ dup * ] [ + ] map-reduce ] compile-call
] unit-test

{ 4.5 } [
    float-array{ 1.0 3.5 }
    [ { float-array } declare 0.0 [ + ] reduce ] compile-call
] unit-test

{ float-array{ 2.0 4.5 } } [
    float-array{ 1.0 3.5 }
    [ { float-array } declare [ 1 + ] map ] compile-call
] unit-test

{ t } [
    [ double-array{ 1.0 2.0 3.0 } 0.0 [ + ] reduce sqrt ] compile-call
    2.44948 0.0001 ~
] unit-test

{ 7.5 3 } [
    [
        double-array{ 1.0 2.0 3.0 }
        1.5 [ + ] reduce dup 0.0 < [ 2 ] [ 3 ] if
    ] compile-call
] unit-test
