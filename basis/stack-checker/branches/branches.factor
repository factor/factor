! Copyright (C) 2008, 2010 Slava Pestov, Joe Groff.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators effects fry kernel locals math
math.order namespaces quotations sequences stack-checker.backend
stack-checker.errors stack-checker.recursive-state
stack-checker.row-polymorphism stack-checker.state
stack-checker.values stack-checker.visitor vectors words ;
FROM: sequences.private => dispatch ;
IN: stack-checker.branches

SYMBOLS: +bottom+ +top+ ;

: pad-with-bottom ( seq -- newseq )
    ! Terminated branches are padded with bottom values which
    ! unify with literals.
    dup empty? [
        dup longest length
        '[ _ +bottom+ pad-head ] map
    ] unless ;

: remove-bottom ( seq -- seq' )
    +bottom+ swap remove ;

TUPLE: branch-result
    meta-d
    inner-d-index
    input-count
    quotation
    stack-visitor
    terminated?
    branch-in
    branch-out
    knowns ;

SYMBOLS: combinator quotations ;

: simple-unbalanced-branches-error ( word quots actuals -- * )
    >array dup length [ ( ..a -- ..b ) ] replicate swap
    unbalanced-branches-error ;

<PRIVATE

: branch-result-effect ( branch -- effect )
    [ branch-in>> "x" <array> ] [ branch-out>> "x" <array> ] bi
    f <terminated-effect> ;

: report-unbalanced-branches ( branches -- * )
    [ terminated?>> ] reject
    [ [ quotation>> ] map ] [ [ branch-result-effect ] map ] bi
    [ combinator get ] 2dip
    simple-unbalanced-branches-error ;

:: known-compatible? ( k1 k2 -- ? )
    k1 k2 eq? [ t ] [
        k1 runtime-effect? k2 runtime-effect? and [
            k1 effect>> k2 effect>> effect=
        ] [ f ] if
    ] if ;

:: branch-slot-known ( branch max-in j kv -- known )
    max-in branch input-count>> - :> pad
    j pad < [ f ] [
        j pad - branch meta-d>> nth :> val
        branch knowns>> [| br-knowns |
            val br-knowns key? [ val br-knowns at ] [ val kv at ] if
        ] [
            val kv at
        ] if*
    ] if ;

:: unify-slot ( branches max-in j kv -- value )
    f :> first-found?!
    f :> first-known!
    t :> all-same?!
    branches [| b |
        b terminated?>> [
            all-same? [
                b max-in j kv branch-slot-known :> k
                first-found? [
                    first-known k known-compatible? [ f all-same?! ] unless
                ] [
                    k first-known!
                    t first-found?!
                ] if
            ] when
        ] unless
    ] each
    all-same? first-known and [ make-known ] [ <value> ] if* ;

:: build-phi-inputs ( branches max-in out-len -- phi-in )
    branches [| b |
        b terminated?>> [
            out-len +bottom+ <array>
        ] [
            max-in b input-count>> - :> pad
            pad 0 = [
                b meta-d>>
            ] [
                pad +top+ <repetition> b meta-d>> append
            ] if
        ] if
    ] map ;

PRIVATE>

:: compute-phi-function ( branches -- )
    branches empty? [
        0 input-count set
        V{ } clone (meta-d) set
        stack-visitor get [ { } { } { } #phi, ] when
        terminate
    ] [
        branches first inner-d-index>> :> min-inner!
        branches first input-count>> :> max-in!
        f :> has-active?!
        0 :> expected-height!
        branches [| b |
            b inner-d-index>> min-inner min min-inner!
            b input-count>> max-in max max-in!
            b terminated?>> [
                b meta-d>> length b input-count>> - :> h
                has-active? [
                    h expected-height = [ branches report-unbalanced-branches ] unless
                ] [
                    h expected-height!
                    t has-active?!
                ] if
            ] unless
        ] each
        min-inner inner-d-index set
        max-in input-count set
        has-active? [
            max-in expected-height + :> out-len
            known-values get :> kv
            stack-visitor get [
                out-len <iota> [| j | branches max-in j kv unify-slot ] map :> phi-out
                branches max-in out-len build-phi-inputs
                phi-out
                branches [ terminated?>> ] map
                #phi,
                phi-out >vector (meta-d) set
            ] [
                out-len <vector> :> phi-out
                out-len [| j | branches max-in j kv unify-slot phi-out push ] each-integer
                phi-out (meta-d) set
            ] if
        ] [
            V{ } clone (meta-d) set
            stack-visitor get [
                branches length f <array>
                { }
                branches [ terminated?>> ] map
                #phi,
            ] when
            terminate
        ] if
    ] if ;

: copy-inference ( -- )
    (meta-d) [ clone ] change
    literals [ clone ] change
    input-count [ ] change
    inner-d-index [ ] change
    terminated? [ ] change
    t known-value-undo set ;

:: finish-branch-knowns ( -- knowns/f )
    known-value-undo get dup t eq? [ drop f ] [
        :> undo
        terminated? get [ f ] [
            undo keys [ dup known ] H{ } map>assoc
        ] if
        known-values get :> kv
        undo [| value old-known |
            old-known [ value kv set-at ] [ value kv delete-at ] if*
        ] assoc-each
    ] if ;

: collect-variables ( branch-in branch-out knowns -- result )
    [
        (meta-d) get
        inner-d-index get
        input-count get
        quotation get
        stack-visitor get
        terminated? get
    ] 3dip
    branch-result boa ;

GENERIC: infer-branch-body ( branch -- )

M: literal-tuple infer-branch-body
    [ value>> quotation set ] [ infer-literal-quot ] bi ;

M: declared-effect infer-branch-body
    [ [ known>> infer-branch-body ] keep ] with-effect-here check-declared-effect ;

M: word infer-branch-body
    >quotation <literal> infer-branch-body ;

M: object infer-branch-body
    <literal> infer-branch-body ;

:: infer-branch ( literal -- result )
    [
        copy-inference
        nest-visitor
        meta-d length :> old-d-len
        input-count get :> old-in
        [ literal infer-branch-body ] with-inner-d :> inner-d
        old-d-len inner-d - input-count get old-in - + :> b-in
        terminated? get [ 0 ] [ meta-d length inner-d - ] if :> b-out
        b-in b-out finish-branch-knowns collect-variables
    ] with-scope ;

: infer-branches ( branches -- input children data )
    [ pop-d ] dip
    [ infer-branch ] map
    stack-visitor get [ [ [ stack-visitor>> ] map ] keep ] [ f swap ] if ; inline

: (infer-if) ( branches -- )
    infer-branches
    stack-visitor get [ [ first2 #if, ] dip ] [ [ 2drop ] dip ] if
    compute-phi-function ;

GENERIC: indirect-branch? ( known -- ? )
M: object indirect-branch? drop f ;
M: curried-effect indirect-branch? drop t ;
M: composed-effect indirect-branch? drop t ;
M: runtime-effect indirect-branch? drop t ;
M: declared-effect indirect-branch? known>> indirect-branch? ;

: declare-if-effects ( -- )
    H{ } clone V{ } clone
    [ [ \ if ( ..a -- ..b ) ] 2dip 0 declare-effect-d ]
    [ [ \ if ( ..a -- ..b ) ] 2dip 1 declare-effect-d ] 2bi ;

: branch-known ( value -- branch )
    dup literal drop known ;

: infer-if ( -- )
    \ if combinator set
    2 literals-available? [
        (infer-if)
    ] [
        drop 2 ensure-d
        dup [ known indirect-branch? ] any? [
            drop
            declare-if-effects
            [ rot [ drop call ] [ nip call ] if ]
            infer-quot-here
        ] [
            2 shorten-d
            [ stack-visitor get [ #drop, ] [ drop ] if ]
            [ [ branch-known ] map (infer-if) ] bi
        ] if
    ] if ;

: infer-dispatch ( -- )
    \ dispatch combinator set
    pop-literal dup array? [ \ dispatch bad-macro-input ] unless
    dup empty? [
        drop pop-d stack-visitor get [ 1array #drop, ] [ drop ] if terminate
    ] [
        infer-branches
        stack-visitor get [ [ #dispatch, ] dip ] [ [ 2drop ] dip ] if
        compute-phi-function
    ] if ;
