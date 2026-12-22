! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.c-types arrays assocs classes classes.algebra
classes.algebra.private classes.maybe classes.tuple.private
combinators combinators.private combinators.short-circuit compiler.tree
compiler.tree.propagation.constraints compiler.tree.propagation.info
compiler.tree.propagation.inlining compiler.tree.propagation.nodes
compiler.tree.propagation.slots continuations fry kernel layouts make
math math.intervals math.private sequences sequences.private sets
stack-checker.dependencies words ;
IN: compiler.tree.propagation.simple

M: #introduce propagate-before
    out-d>> [ object-info swap set-value-info ] each ;

M: #push propagate-before
    [ literal>> <literal-info> ] [ out-d>> first ] bi
    set-value-info ;

M: #declare propagate-before
    ! We need to force the caller word to recompile when the
    ! classes mentioned in the declaration are redefined, since
    ! now we're making assumptions about their definitions.
    declaration>> [
        [ add-depends-on-class ]
        [ <class-info> swap refine-value-info ]
        bi
    ] assoc-each ;

: predicate-constraints ( value class boolean-value -- constraint )
    [ [ is-instance-of ] dip t--> ]
    [ [ class-not is-instance-of ] dip f--> ]
    3bi 2array ;

: custom-constraints ( #call quot -- )
    over out-d>> length 1 = [
        over in-d>> length {
            { 1 [
                [ [ in-d>> first-unsafe ] [ out-d>> first-unsafe ] bi ] dip
                ( in1 out -- constraint ) call-effect-unsafe assume
            ] }
            { 2 [
                [ [ in-d>> first2-unsafe ] [ out-d>> first-unsafe ] bi ] dip
                ( in1 in2 out -- constraint ) call-effect-unsafe assume
            ] }
            [
                drop
                [ [ in-d>> ] [ out-d>> ] bi append ] dip
                with-datastack first assume
            ]
        } case
    ] [
        [ [ in-d>> ] [ out-d>> ] bi append ] dip
        with-datastack first assume
    ] if ;

: compute-constraints ( #call word -- )
    dup "constraints" word-prop [ nip custom-constraints ] [
        dup predicate? [
            [ [ in-d>> first ] [ out-d>> first ] bi ]
            [ "predicating" word-prop ] bi*
            swap predicate-constraints assume
        ] [ 2drop ] if
    ] if* ;

ERROR: invalid-outputs #call infos ;

: check-outputs ( #call infos -- infos )
    over out-d>> over 2length =
    [ nip ] [ invalid-outputs ] if ;

: call-outputs-quot-fallback ( #call word -- infos )
    dupd
    [ in-d>> [ value-info ] map ]
    [ "outputs" word-prop ] bi*
    with-datastack check-outputs ;

: call-outputs-quot ( #call word -- infos )
    over out-d>> length {
        { 1 [
            over in-d>> length {
                { 1 [
                    [ in-d>> first-unsafe value-info ] [ "outputs" word-prop ] bi*
                    ( info1 -- info ) call-effect-unsafe 1array
                ] }
                { 2 [
                    [ in-d>> first2-unsafe [ value-info ] bi@ ] [ "outputs" word-prop ] bi*
                    ( info1 info2 -- info ) call-effect-unsafe 1array
                ] }
                { 3 [
                    [ in-d>> first3-unsafe [ value-info ] tri@ ] [ "outputs" word-prop ] bi*
                    ( info1 info2 info3 -- info ) call-effect-unsafe 1array
                ] }
                [ drop call-outputs-quot-fallback ]
            } case
        ] }
        { 2 [
            over in-d>> length {
                { 1 [
                    [ in-d>> first-unsafe value-info ] [ "outputs" word-prop ] bi*
                    ( info1 -- info1' info2' ) call-effect-unsafe 2array
                ] }
                { 2 [
                    [ in-d>> first2-unsafe [ value-info ] bi@ ] [ "outputs" word-prop ] bi*
                    ( info1 info2 -- info1' info2' ) call-effect-unsafe 2array
                ] }
                [ drop call-outputs-quot-fallback ]
            } case
        ] }
        [ drop call-outputs-quot-fallback ]
    } case ;

: call-value-outputs-quot ( #call word -- infos )
    over [ in-d>> length 2 = ] [ out-d>> length 1 = ] bi and [
        [ in-d>> first2-unsafe ] [ "value-outputs" word-prop ] bi*
        ( v1 v2 -- info ) call-effect-unsafe 1array
    ] [
        dupd
        [ in-d>> ]
        [ "value-outputs" word-prop ] bi*
        with-datastack check-outputs
    ] if ;

: literal-inputs? ( #call -- ? )
    in-d>> [ value-info literal?>> ] all? ;

: input-classes-match? ( #call word -- ? )
    [ in-d>> ] [ "input-classes" word-prop ] bi*
    [ [ value-info literal>> ] dip instance? ] 2all? ;

: foldable-call? ( #call word -- ? )
    {
        [ nip foldable? ]
        [ drop literal-inputs? ]
        [ input-classes-match? ]
    } 2&& ;

: (fold-call) ( #call word -- info )
    [ [ out-d>> ] [ in-d>> [ value-info literal>> ] map ] bi ] [ '[ _ execute ] ] bi*
    '[ _ _ with-datastack [ <literal-info> ] map nip ]
    [ drop length [ object-info ] replicate ]
    recover ;

: fold-call ( #call word -- )
    over undo-inlining drop
    [ (fold-call) ] [ drop out-d>> ] 2bi set-value-infos ;

: predicate-output-infos/literal ( info class -- info )
    [ literal>> ] dip
    '[ _ _ instance? <literal-info> ]
    [ drop object-info ]
    recover ;

: predicate-output-infos/class ( info class -- info )
    [ class>> ] dip evaluate-class-predicate
    dup +incomparable+ eq? [ drop object-info ] [ <literal-info> ] if ;

: predicate-output-infos ( info class -- info )
    over literal?>>
    [ predicate-output-infos/literal ]
    [ predicate-output-infos/class ]
    if ;

: propagate-predicate ( #call word -- infos )
    [ in-d>> first value-info ]
    [ "predicating" word-prop ] bi*
    [ nip +conditional+ depends-on ]
    [ predicate-output-infos 1array ] 2bi ;

: default-output-value-infos ( #call word -- infos )
    "default-output-classes" word-prop or?
    [ class-infos ] [ out-d>> length object-info <repetition> ] if ;

: output-value-infos ( #call word -- infos )
    {
        { [ dup \ <tuple-boa> eq? ] [ drop propagate-<tuple-boa> ] }
        { [ dup sequence-constructor? ] [ propagate-sequence-constructor ] }
        { [ dup predicate? ] [ propagate-predicate ] }
        { [ dup "value-outputs" word-prop ] [ call-value-outputs-quot ] }
        { [ dup "outputs" word-prop ] [ call-outputs-quot ] }
        [ default-output-value-infos ]
    } cond ;

M: #call propagate-before
    dup word>> {
        { [ 2dup foldable-call? ] [ fold-call ] }
        { [ 2dup do-inlining ] [
            [ output-value-infos ] [ drop out-d>> ] 2bi refine-value-infos
        ] }
        [ [ output-value-infos ] [ drop out-d>> ] 2bi set-value-infos ]
    } cond ;

: float>fixnum-in-range-value? ( value -- ? )
    dup value-non-nan? [
        value-non-nan-interval dup interval? [
            most-negative-fixnum >float
            most-positive-fixnum 1 + >float [a,b) interval-subset?
        ] [ drop f ] if
    ] [ drop f ] if ;

M: #call annotate-node
    [ dup [ in-d>> ] [ out-d>> ] bi append (annotate-node) ] keep
    dup word>> \ float>fixnum eq? [
        dup in-d>> first float>fixnum-in-range-value? [
            t "float>fixnum-in-range?" rot info>> set-at
        ] [ drop ] if
    ] [ drop ] if ;

: propagate-input-infos ( node infos/f -- )
    [ swap in-d>> refine-value-infos ] [ drop ] if* ;

M: #call propagate-after
    ! Annotate the call before its result constrains its own inputs. Otherwise
    ! predicate folding can record a dependency that assumes its conclusion.
    [
        dup body>> [ drop ] [
            dup word>> 2dup foldable-call?
            [ 2drop ] [ compute-constraints ] if
        ] if
    ] [ dup word>> word>input-infos propagate-input-infos ] bi ;

: propagate-alien-invoke ( node -- )
    [ out-d>> ] [ params>> return>> ] bi
    [ drop ] [ c-type-class <class-info> swap first set-value-info ] if-void ;

M: #alien-node propagate-before propagate-alien-invoke ;

M: #alien-node annotate-node dup in-d>> (annotate-node) ;

M: #alien-callback propagate-around child>> (propagate) ;

M: #return annotate-node dup in-d>> (annotate-node) ;
