! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien alien.accessors alien.data.private arrays
assocs byte-arrays byte-vectors classes classes.algebra
classes.tuple classes.tuple.private combinators
combinators.short-circuit compiler.tree.comparisons
compiler.tree.propagation.constraints
compiler.tree.propagation.info compiler.tree.propagation.simple
compiler.tree.propagation.slots fry generic generic.math hashtables
kernel kernel.private layouts locals math math.floats.private
math.functions math.integers.private math.intervals math.libm
math.order math.parser math.partial-dispatch math.private namespaces sbufs
sequences slots.private splitting stack-checker.dependencies
strings strings.private vectors words ;
FROM: alien.c-types => (signed-interval) (unsigned-interval) ;
IN: compiler.tree.propagation.known-words

{ + - * / }
[ { number number } "input-classes" set-word-prop ] each

{ /f /i mod < > <= >= u< u> u<= u>= }
[ { real real } "input-classes" set-word-prop ] each

\ /mod { rational rational } "input-classes" set-word-prop

{ bitand bitor bitxor shift }
[ { integer integer } "input-classes" set-word-prop ] each

\ bitnot { integer } "input-classes" set-word-prop

: math-closure ( class -- newclass )
    { fixnum bignum integer rational float real number object }
    [ class<= ] with find nip ;

: fits-in-fixnum? ( interval -- ? )
    fixnum-interval interval-subset? ;

: won't-overflow? ( class interval -- ? )
    [ fixnum class<= ] [ fits-in-fixnum? ] bi* and ;

: may-overflow ( class interval -- class' interval' )
    over null-class? [
        2dup won't-overflow?
        [ [ integer math-class-max ] dip ] unless
    ] unless ;

: may-be-rational ( class interval -- class' interval' )
    over null-class? [
        [ rational math-class-max ] dip
    ] unless ;

: ensure-math-class ( class must-be -- class' )
    [ class<= ] most ;

! Arithmetic can demote a bignum result to a fixnum. Explicit conversions
! still retain their requested representation.
: normalize-integer-result ( class interval -- class' interval' )
    over null-class? [
        over integer class<= [
            over fixnum class<= [
                nip dup fits-in-fixnum? fixnum integer ? swap
            ] unless
        ] when
    ] unless ;

: number-valued ( class interval -- class' interval' )
    [ number ensure-math-class ] dip normalize-integer-result ;

: fixnum-valued ( class interval -- class' interval' )
    over null-class? [
        [ drop fixnum ] dip
    ] unless ;

: integer-valued ( class interval -- class' interval' )
    [ integer ensure-math-class ] dip normalize-integer-result ;

: real-valued ( class interval -- class' interval' )
    [ real ensure-math-class ] dip normalize-integer-result ;

: float-valued ( class interval -- class' interval' )
    over null-class? [
        [ drop float ] dip
    ] unless ;

: unary-op-class ( info -- newclass )
    class>> dup null-class? [ drop null ] [ math-closure ] if ;

: unary-op-interval ( info quot -- newinterval )
    [
        dup class>> real classes-intersect?
        [ interval>> ] [ drop full-interval ] if
    ] dip call ; inline

: unary-op ( word interval-quot post-proc-quot -- )
    '[
        [ unary-op-class ] [ _ unary-op-interval ] bi
        over float classes-intersect? [ interval-closure ] when
        @
        <class/interval-info>
    ] "outputs" set-word-prop ;

{ bitnot fixnum-bitnot bignum-bitnot } [
    [
        dup class>> integer classes-intersect? [
            [ unary-op-class ] [ [ interval-bitnot ] unary-op-interval ] bi
            integer-valued <class/interval-info>
        ] [ drop object-info ] if
    ] "outputs" set-word-prop
] each

\ abs [ interval-abs ] [ may-overflow real-valued ] unary-op

\ absq [ interval-absq ] [ may-overflow real-valued ] unary-op

: merge-classes ( class1 class2 -- class3 )
    2dup [ null-class? ] either? [ 2drop null ] [
        [ math-closure ] bi@ math-class-max
    ] if ;

: binary-op-class ( info1 info2 -- newclass )
    [ class>> ] bi@ merge-classes ;

: binary-op-interval ( info1 info2 quot -- newinterval )
    [ [ interval>> ] bi@ ] dip call ; inline

: binary-op ( word interval-quot post-proc-quot -- )
    '[
        [ binary-op-class ] [ _ binary-op-interval ] 2bi
        over float classes-intersect? [ interval-closure ] when
        @
        <class/interval-info>
    ] "outputs" set-word-prop ;

: float-binary-op-interval ( info1 info2 cls quot -- newinterval )
    [ [ [ interval>> ] bi@ ] dip float classes-intersect? [ [ interval-closure ] bi@ ] when ] dip call ; inline

: float-safe-binary-op ( word interval-quot post-proc-quot -- )
    '[
        2dup binary-op-class dup [ _ float-binary-op-interval ] dip swap
        over float classes-intersect? [ interval-closure ] when
        @
        <class/interval-info>
    ] "outputs" set-word-prop ;

\ + [ [ interval+ ] [ may-overflow number-valued ] float-safe-binary-op ] each-derived-op
\ + [ [ interval+ ] [ number-valued ] float-safe-binary-op ] each-fast-derived-op

\ - [ [ interval- ] [ may-overflow number-valued ] float-safe-binary-op ] each-derived-op
\ - [ [ interval- ] [ number-valued ] float-safe-binary-op ] each-fast-derived-op

\ * [ [ interval* ] [ may-overflow number-valued ] float-safe-binary-op ] each-derived-op
\ * [ [ interval* ] [ number-valued ] float-safe-binary-op ] each-fast-derived-op

\ / [ [ interval/-safe ] [ may-be-rational number-valued ] float-safe-binary-op ] each-derived-op
\ /i [ [ interval/i ] [ may-overflow integer-valued ] binary-op ] each-derived-op
\ /f [ [ interval/f ] [ float-valued ] float-safe-binary-op ] each-derived-op

: mod-merge-classes/intervals ( c1 c2 i1 i2 -- c3 i3 )
    2dup [ empty-interval? ] either? [
        [ merge-classes dup bignum = [ drop integer ] when ]
        [ interval-mod ] 2bi*
    ] [
        [ merge-classes dup bignum = [ drop integer ] when ]
        [ interval-mod ] 2bi*
        over float classes-intersect? over empty-interval? and [
            drop full-interval
        ] when
    ] if
    over integer class<= [
        integral-closure dup fixnum-interval interval-subset? [
            nip fixnum swap
        ] when
    ] when ;

: mod-outputs-info ( info1 info2 fixer-word -- info3 )
    [
        [ [ class>> ] bi@ ] [ [ interval>> ] bi@ ] 2bi
        mod-merge-classes/intervals
    ] dip execute( cls int -- cls' int' ) <class/interval-info> ;

AL{
    { mod real-valued }
    { fmod real-valued }
    { mod-integer-integer integer-valued }
    { mod-fixnum-integer integer-valued }
    { mod-integer-fixnum integer-valued }
    { bignum-mod integer-valued }
    { fixnum-mod fixnum-valued }
} [ '[ _ mod-outputs-info ] "outputs" set-word-prop ] assoc-each

:: rem-interval ( info1 info2 cls -- interval )
    info1 interval>> :> i1
    info2 interval>> :> i2
    i1 i2 interval-rem :> i3
    i1 empty-interval? i2 empty-interval? or not
    cls float classes-intersect? and
    i3 empty-interval? and
    [ full-interval ] [ i3 ] if ;

\ rem [
    [
        2dup binary-op-class dup [ rem-interval ] dip swap
        may-overflow real-valued <class/interval-info>
    ] "outputs" set-word-prop
] each-derived-op

! /mod is the combination of /i and mod, fixnum/mod of /i and fixnum-mod
\ /mod
\ /i \ mod [ "outputs" word-prop ] bi@
'[ _ _ 2bi ] "outputs" set-word-prop

\ fixnum/mod
\ /i \ fixnum-mod [ "outputs" word-prop ] bi@
'[ _ _ 2bi ] "outputs" set-word-prop

: shift-op-class ( info1 info2 -- newclass )
    [ class>> ] bi@
    2dup [ null-class? ] either? [ 2drop null ] [ drop math-closure ] if ;

: shift-op ( word interval-quot post-proc-quot -- )
    '[
        [ shift-op-class ] [ _ binary-op-interval ] 2bi
        @
        <class/interval-info>
    ] "outputs" set-word-prop ;

\ shift [ [ interval-shift-safe ] [ may-overflow integer-valued ] shift-op ] each-derived-op
\ shift [ [ interval-shift-safe ] [ integer-valued ] shift-op ] each-fast-derived-op

\ bitand [ [ interval-bitand ] [ integer-valued ] binary-op ] each-derived-op
\ bitor [ [ interval-bitor ] [ integer-valued ] binary-op ] each-derived-op
\ bitxor [ [ interval-bitxor ] [ integer-valued ] binary-op ] each-derived-op

:: (comparison-constraints) ( in1 in2 op -- constraint )
    in1 value-info interval>> :> i1
    in2 value-info interval>> :> i2
    in1 i1 i2 op assumption is-in-interval
    in2 i2 i1 op swap-comparison assumption is-in-interval
    in1 is-non-nan
    in2 is-non-nan
    4array ;

:: (false-float-comparison-constraints) ( in1 in2 op -- constraint )
    in1 value-info :> info1
    in2 value-info :> info2
    op negate-comparison :> neg-op
    info2 non-nan-info? [
        in1 info1 interval>> info2 interval>> neg-op assumption is-in-non-nan-interval
    ] [ f ] if
    info1 non-nan-info? [
        in2 info2 interval>> info1 interval>> neg-op swap-comparison assumption is-in-non-nan-interval
    ] [ f ] if
    2array ;

:: comparison-constraints ( in1 in2 out op -- constraint )
    in1 in2 op (comparison-constraints) out t-->
    in1 in2 [ value-info class>> float classes-intersect? not ] both? [
        in1 in2 op negate-comparison (comparison-constraints) out f-->
    ] [
        in1 in2 op (false-float-comparison-constraints) out f-->
    ] if 2array ;

: define-comparison-constraints ( word op -- )
    '[ _ comparison-constraints ] "constraints" set-word-prop ;

comparison-ops
[ dup '[ _ define-comparison-constraints ] each-derived-op ] each

! Remove redundant comparisons
: fold-comparison ( info1 info2 word -- info )
    3dup [ [ interval>> ] bi@ ] dip interval-comparison {
        { incomparable [ 3drop object-info ] }
        { t [
            drop [ non-nan-info? ] both?
            [ t <literal-info> ] [ object-info ] if
        ] }
        { f [ 3drop f <literal-info> ] }
    } case ;

: fold-comparison-values ( in1 in2 word -- info )
    3dup [ [ value-info interval>> ] bi@ ] dip interval-comparison {
        { t [
            drop [ value-non-nan? ] both?
            [ t <literal-info> ] [ object-info ] if
        ] }
        { f [ 3drop f <literal-info> ] }
        { incomparable [
            [ 2dup [ value-info class>> real class<= ] both? ] dip swap [
                [ [ value-non-nan-interval ] bi@ ] dip interval-comparison
                f eq? [ f <literal-info> ] [ object-info ] if
            ] [ 3drop object-info ] if
        ] }
    } case ;

comparison-ops [
    [ dup '[ [ _ fold-comparison ] "outputs" set-word-prop ] each-derived-op ]
    [ dup '[ [ _ fold-comparison-values ] "value-outputs" set-word-prop ] each-derived-op ]
    bi
] each

generic-comparison-ops [
    dup specific-comparison
    [ '[ _ fold-comparison ] "outputs" set-word-prop ]
    [ '[ _ fold-comparison-values ] "value-outputs" set-word-prop ]
    2bi
] each

: maybe-or-never ( ? -- info )
    [ object-info ] [ f <literal-info> ] if ;

: info-intervals-intersect? ( info1 info2 -- ? )
    2dup [ class>> real class<= ] both?
    [ [ interval>> ] bi@ intervals-intersect? ] [ 2drop t ] if ;

: value-intervals-intersect? ( in1 in2 -- ? )
    2dup [ value-info class>> real class<= ] both?
    [ [ value-non-nan-interval ] bi@ intervals-intersect? ] [ 2drop t ] if ;

{ number= bignum= float= } [
    [
        info-intervals-intersect? maybe-or-never
    ] "outputs" set-word-prop
] each

{ number= bignum= float= } [
    [
        value-intervals-intersect? maybe-or-never
    ] "value-outputs" set-word-prop
] each

:: exclude-integer-endpoint ( val lit -- constraint/f )
    val value-info :> info
    info class>> integer class<= info interval>> interval? and [
        info interval>> [ from>> ] [ to>> ] bi :> ( from to )
        from first2 :> ( a closed-a? )
        to first2 :> ( b closed-b? )
        {
            { [ closed-a? a integer? and a lit = and ] [
                val lit 1 + closed-point to <interval> is-in-interval
            ] }
            { [ closed-b? b integer? and b lit = and ] [
                val from lit 1 - closed-point <interval> is-in-interval
            ] }
            [ f ]
        } cond
    ] [ f ] if ;

:: eq?-fixnum-constraints ( val lit out -- constraint )
    val lit is-equal-to out t-->
    val lit exclude-integer-endpoint [ out f--> 2array ] when* ;

: info-classes-intersect? ( info1 info2 -- ? )
    [ class>> ] bi@ classes-intersect? ;

:: eq?-constraints ( in1 in2 out -- constraint/f )
    in2 value-info literal>> dup fixnum? [
        in1 swap out eq?-fixnum-constraints
    ] [
        drop in1 value-info literal>> dup fixnum? [
            in2 swap out eq?-fixnum-constraints
        ] [ drop f ] if
    ] if ;

\ eq? [ eq?-constraints ] "constraints" set-word-prop

\ eq? [
    {
        [ info-intervals-intersect? ]
        [ info-classes-intersect? ]
    } 2&& maybe-or-never
] "outputs" set-word-prop

: truncate-endpoint ( endpoint -- endpoint' )
    first dup fp-infinity? [ f ] [ truncate >integer t ] if 2array ;

: truncate-interval ( info -- interval' )
    dup interval>> dup interval? [
        [ from>> truncate-endpoint ] [ to>> truncate-endpoint ] bi <interval>
        swap dup class>> float classes-intersect? [
            dup non-nan-info? not
            swap interval>> [ from>> first fp-infinity? ] [ to>> first fp-infinity? ] bi or or
            [ 0 [a,a] interval-union ] when
        ] [ drop ] if
    ] [ nip ] if ;

: float-endpoint ( endpoint -- endpoint' )
    first >float t 2array ;

: float-interval ( interval -- interval' )
    dup interval? [
        [ from>> float-endpoint ] [ to>> float-endpoint ] bi <interval>
    ] when ;

: clamp-fixnum-endpoint ( endpoint -- endpoint' )
    first {
        { [ dup 1/0. = ] [ drop most-positive-fixnum ] }
        { [ dup -1/0. = ] [ drop most-negative-fixnum ] }
        [ truncate >integer most-negative-fixnum most-positive-fixnum clamp ]
    } cond t 2array ;

: float>fixnum-interval ( info -- interval' )
    dup interval>> dup interval? [
        [ from>> clamp-fixnum-endpoint ] [ to>> clamp-fixnum-endpoint ] bi <interval>
        swap non-nan-info? [ 0 [a,a] interval-union ] unless
    ] [ nip ] if ;

: >fixnum-interval ( info -- interval' )
    dup class>> float class<= [
        float>fixnum-interval
    ] [
        dup interval>> dup interval? [
            [ from>> first fp-infinity? ] [ to>> first fp-infinity? ] bi or
            [ drop fixnum-interval ] [ truncate-interval ] if
        ] [ drop truncate-interval ] if
    ] if ;

\ float>fixnum [
    fixnum swap float>fixnum-interval <class/interval-info>
] "outputs" set-word-prop

\ >fixnum [
    fixnum swap >fixnum-interval <class/interval-info>
] "outputs" set-word-prop

AL{
    { bignum>fixnum fixnum }
    { bignum>fixnum-strict fixnum }
    { integer>fixnum fixnum }
    { integer>fixnum-strict fixnum }

    { >bignum bignum }
    { float>bignum bignum }
} [
    '[ _ swap truncate-interval <class/interval-info> ] "outputs" set-word-prop
] assoc-each

AL{
    { >float float }
    { bignum>float float }
} [
    '[ _ swap interval>> float-interval <class/interval-info> ] "outputs" set-word-prop
] assoc-each

\ >integer [
    integer swap truncate-interval
    normalize-integer-result <class/interval-info>
] "outputs" set-word-prop

! For these we limit the output interval
\ fixnum>bignum [
    bignum swap interval>> fixnum-interval interval-intersect
    <class/interval-info>
] "outputs" set-word-prop

\ fixnum>float [
    float swap interval>> fixnum-interval interval-intersect
    float-interval <class/interval-info>
] "outputs" set-word-prop

{ >float fixnum>float bignum>float } [
    [
        swap value-non-nan? [ is-non-nan ] [ drop f ] if
    ] "constraints" set-word-prop
] each

AL{
    { >array array }
    { >vector vector }
    { >string string }
    { >sbuf sbuf }
    { >byte-array byte-array }
    { >byte-vector byte-vector }
    { >hashtable hashtable }
} [
    '[ drop _ <class-info> ] "outputs" set-word-prop
] assoc-each

{ numerator denominator }
[ [ drop integer <class-info> ] "outputs" set-word-prop ] each

\ >fraction [
    drop integer <class-info> dup
] "outputs" set-word-prop

{ (log2) fixnum-log2 bignum-log2 } [
    [
        [ class>> ] [ interval>> interval-log2 ] bi
        normalize-integer-result <class/interval-info>
    ] "outputs" set-word-prop
] each

\ string-nth-fast [
    2drop fixnum 0 255 [a,b] <class/interval-info>
] "outputs" set-word-prop

{
    alien-signed-1
    alien-unsigned-1
    alien-signed-2
    alien-unsigned-2
    alien-signed-4
    alien-unsigned-4
    alien-signed-8
    alien-unsigned-8
} [
    dup name>> {
        { [ "alien-signed-" ?head ] [ string>number (signed-interval) ] }
        { [ "alien-unsigned-" ?head ] [ string>number (unsigned-interval) ] }
    } cond [a,b]
    [ fits-in-fixnum? fixnum integer ? ] keep <class/interval-info>
    '[ 2drop _ ] "outputs" set-word-prop
] each

\ alien-cell [
    2drop alien \ f class-or <class-info>
] "outputs" set-word-prop

\ <displaced-alien> [
    [ interval>> 0 swap interval-contains? ] dip
    class>> alien class-or alien ? <class-info>
] "outputs" set-word-prop

\ <tuple> [
    literal>> dup array? [ first ] [ drop tuple ] if <class-info>
] "outputs" set-word-prop

\ <tuple-boa> [
    literal>> dup array? [ first ] [ drop tuple ] if <class-info>
    [ clear ] dip
] "outputs" set-word-prop

\ new [
    literal>> dup tuple-class? [ drop tuple ] unless <class-info>
] "outputs" set-word-prop

! the output of (clone) has the same type as the input
: cloned-value-info ( value-info -- value-info' )
    clone f >>literal f >>literal?
    [ [ dup [ cloned-value-info ] when ] map ] change-slots ;

\ (clone) [ cloned-value-info ] "outputs" set-word-prop

\ slot [
    dup literal?>>
    [ literal>> swap value-info-slot ] [ 2drop object-info ] if
] "outputs" set-word-prop

\ instance? [
    [ value-info ] dip over literal>> classoid? [
        [ literal>> ] dip predicate-constraints
    ] [ 3drop f ] if
] "constraints" set-word-prop

\ instance? [
    ! We need to force the caller word to recompile when the class
    ! is redefined, since now we're making assumptions about the
    ! class definition itself.
    dup literal>> classoid?
    [
        literal>>
        [ add-depends-on-class ]
        [ predicate-output-infos ]
        bi
    ] [ 2drop object-info ] if
] "outputs" set-word-prop

! Unlike the other words in math.libm, fsqrt is not inline
! since it has an intrinsic, so we need to give it outputs here.
\ fsqrt { float } "default-output-classes" set-word-prop

! Find a less repetitive way of doing this
: float-minmax-output ( info1 info2 quot -- info )
    over non-nan-info? [
        [ [ interval>> ] bi@ ] dip call
        float swap <class/interval-info>
    ] [ 3drop float <class-info> ] if ; inline

\ float-min { float float } "input-classes" set-word-prop
\ float-min [ [ interval-min ] float-minmax-output ] "outputs" set-word-prop

\ float-max { float float } "input-classes" set-word-prop
\ float-max [ [ interval-max ] float-minmax-output ] "outputs" set-word-prop

\ float-abs { float } "input-classes" set-word-prop
\ float-abs [
    dup non-nan-info? [
        interval>> interval-abs float swap <class/interval-info>
    ] [ drop float <class-info> ] if
] "outputs" set-word-prop

\ float-sign-bit { float } "input-classes" set-word-prop
\ float-sign-bit [
    drop fixnum 0 1 [a,b] <class/interval-info>
] "outputs" set-word-prop

\ fixnum-min { fixnum fixnum } "input-classes" set-word-prop
\ fixnum-min [ interval-min ] [ fixnum-valued ] binary-op

\ fixnum-max { fixnum fixnum } "input-classes" set-word-prop
\ fixnum-max [ interval-max ] [ fixnum-valued ] binary-op

\ local-allot { alien } "default-output-classes" set-word-prop

\ tag [
    drop fixnum 0 num-types get [a,b) <class/interval-info>
] "outputs" set-word-prop

! Primitive resize operations

: propagate-resize-fixed-length-sequence ( n-info in-info class -- out-info )
    nip <sequence-info> ;

AL{ { resize-array array }
  { resize-byte-array byte-array }
  { resize-string string } }
[
    [ propagate-resize-fixed-length-sequence ] curry
    "outputs" set-word-prop
] assoc-each

\ bignum-gcd [ 2drop integer <class-info> ] "outputs" set-word-prop

float \ fp-nan? lookup-method [
    [
        dup literal?>>
        [ literal>> fp-nan? <literal-info> ]
        [ drop boolean <class-info> ] if
    ] "outputs" set-word-prop
] when*
