! Copyright (C) 2008, 2010 Slava Pestov, Joe Groff.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators effects grouping
kernel math namespaces quotations sequences
stack-checker.backend stack-checker.errors
stack-checker.recursive-state stack-checker.row-polymorphism
stack-checker.state stack-checker.values stack-checker.visitor
vectors words ;
FROM: sequences.private => dispatch ;
IN: stack-checker.branches

: balanced? ( pairs -- ? )
    [ second ] filter [ first2 length - ] map all-equal? ;

SYMBOLS: +bottom+ +top+ ;

: unify-inputs ( max-input-count input-count meta-d -- new-meta-d )
    ! Introduced values can be anything, and don't unify with
    ! literals.
    [ [ - +top+ <repetition> ] dip append ] [ 2drop f ] if* ;

: pad-with-bottom ( seq -- newseq )
    ! Terminated branches are padded with bottom values which
    ! unify with literals.
    dup empty? [
        dup longest length
        '[ _ +bottom+ pad-head ] map
    ] unless ;

: phi-inputs ( max-input-count pairs -- newseq )
    dup empty? [ nip ] [
        swap '[ [ _ ] dip first2 unify-inputs ] map
        pad-with-bottom
    ] if ;

: remove-bottom ( seq -- seq' )
    +bottom+ swap remove ;

<PRIVATE

:: same-runtime-effect? ( knowns -- ? )
    knowns [ runtime-effect? ] all? [
        knowns first effect>> :> effect
        knowns [ effect>> effect effect= ] all?
    ] [ f ] if ;

: same-known? ( knowns -- ? )
    dup all-eq? [ drop t ] [ same-runtime-effect? ] if ;

PRIVATE>

: branch-value-known ( value knowns/f -- known )
    [ 2dup key? [ at ] [ drop known ] if ] [ known ] if* ;

:: unify-values-with-knowns ( values knowns-seq -- phi-out )
    V{ } clone :> knowns
    values knowns-seq [| val br-knowns |
        val +bottom+ eq? [
            val br-knowns branch-value-known knowns push
        ] unless
    ] 2each
    knowns [ <value> ] [
        dup same-known? [ first make-known ] [ drop <value> ] if
    ] if-empty ;

: unify-values ( values -- phi-out )
    remove-bottom
    [ <value> ] [
        [ known ] map dup same-known?
        [ first make-known ] [ drop <value> ] if
    ] if-empty ;

: phi-outputs ( phi-in knowns-seq -- stack )
    dup [ ] any? [
        [ flip ] dip '[ _ unify-values-with-knowns ] map
    ] [
        drop flip [ unify-values ] map
    ] if ;

SYMBOLS: combinator quotations ;

: simple-unbalanced-branches-error ( word quots actuals -- * )
    >array dup length [ ( ..a -- ..b ) ] replicate swap
    unbalanced-branches-error ;

:: unify-branches ( ins stacks knowns-seq actuals -- in phi-in phi-out )
    ins stacks zip [ 0 { } { } ] [
        [ keys maximum ] [ ] [ balanced? ] tri
        [ dupd phi-inputs dup knowns-seq phi-outputs ] [
            2drop combinator get quotations get actuals
            simple-unbalanced-branches-error
        ] if
    ] if-empty ;

: branch-variable ( seq symbol -- seq )
    '[ _ of ] map ;

: active-variable ( seq symbol -- seq )
    [ [ terminated? over at [ drop f ] when ] map ] dip
    branch-variable ;

SYMBOLS: branch-effect branch-knowns ;

: datastack-phi ( seq -- phi-in phi-out )
    [
        {
            [ input-count branch-variable ]
            [ [ inner-d-index branch-variable minimum inner-d-index set ] unless-empty ]
            [ (meta-d) active-variable ]
            [ branch-knowns active-variable ]
        } cleave
    ] [ branch-effect active-variable sift ] bi
    unify-branches
    [ input-count set ] [ ] [ dup >vector (meta-d) set ] tri* ;

: terminated-phi ( seq -- terminated )
    terminated? branch-variable ;

: terminate-branches ( seq -- )
    [ terminated? of ] all? [ terminate ] when ;

: compute-phi-function ( seq -- )
    [ quotation active-variable sift quotations set ]
    [ [ datastack-phi ] [ terminated-phi ] bi #phi, ]
    [ terminate-branches ]
    tri ;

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

: collect-variables ( -- hash )
    {
        (meta-d)
        (meta-r)
        current-word
        inner-d-index
        input-count
        literals
        quotation
        recursive-state
        stack-visitor
        terminated?
        branch-effect
        branch-knowns
    } [ dup get ] H{ } map>assoc ;

GENERIC: infer-branch-body ( branch -- )

M: literal-tuple infer-branch-body
    [ value>> quotation set ] [ infer-literal-quot ] bi ;

M: declared-effect infer-branch-body
    [ [ known>> infer-branch-body ] keep ] with-effect-here check-declared-effect ;

M: word infer-branch-body
    >quotation <literal> infer-branch-body ;

M: object infer-branch-body
    <literal> infer-branch-body ;

: infer-branch-effect ( quot -- )
    meta-d length input-count get
    [ with-inner-d ] 2dip (effect-here) branch-effect set ; inline

: infer-branch ( literal -- namespace )
    [
        copy-inference
        nest-visitor
        [ infer-branch-body ] infer-branch-effect
        finish-branch-knowns branch-knowns set
        collect-variables
    ] with-scope ;

: infer-branches ( branches -- input children data )
    [ pop-d ] dip
    [ infer-branch ] map
    [ stack-visitor branch-variable ] keep ; inline

: (infer-if) ( branches -- )
    infer-branches
    [ first2 #if, ] dip compute-phi-function ;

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
            [ #drop, ] [ [ branch-known ] map (infer-if) ] bi
        ] if
    ] if ;

: infer-dispatch ( -- )
    \ dispatch combinator set
    pop-literal dup array? [ \ dispatch bad-macro-input ] unless
    dup empty? [
        drop pop-d 1array #drop, terminate
    ] [
        infer-branches
        [ #dispatch, ] dip compute-phi-function
    ] if ;
