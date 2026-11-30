! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors classes classes.algebra combinators compiler.tree
compiler.tree.combinators compiler.tree.propagation.branches
compiler.tree.propagation.info compiler.tree.propagation.inlining
compiler.utilities fry generic.math kernel layouts locals math
math.intervals math.partial-dispatch math.private namespaces
sequences stack-checker.branches stack-checker.dependencies words ;
IN: compiler.tree.cleanup

GENERIC: delete-node ( node -- )

M: #call-recursive delete-node
    dup label>> calls>> [ node>> eq? ] with reject! drop ;

M: #return-recursive delete-node
    label>> f >>return drop ;

M: node delete-node drop ;

: delete-nodes ( nodes -- ) [ delete-node ] each-node ;

GENERIC: cleanup-tree* ( node -- node/nodes )

: cleanup-tree ( nodes -- nodes' )
    [ cleanup-tree* ] map-flat ;

! Constant folding
: cleanup-folding? ( #call -- ? )
    dup out-d>> [ drop f ] [
        [ node-value-info literal?>> ] with all?
    ] if-empty ;

: (cleanup-folding) ( #call -- nodes )
    [
        [ node-output-infos ] [ out-d>> ] bi
        [ [ literal>> ] dip <#push> ] 2map
    ]
    [ in-d>> <#drop> ]
    bi prefix ;

: >predicate-folding< ( #call -- value-info class result )
    [ dup in-d>> first node-value-info ]
    [ word>> "predicating" word-prop ]
    [ dup out-d>> first node-value-info literal>> ] tri ;

: record-predicate-folding ( #call -- )
    >predicate-folding< pick literal?>>
    [ [ literal>> ] 2dip add-depends-on-instance-predicate ]
    [ [ class>> ] 2dip add-depends-on-class-predicate ]
    if ;

:: record-instance?-folding ( #call -- )
    #call in-d>> first2 :> ( obj-val class-val )
    #call class-val node-value-info :> class-info
    class-info literal?>> [
        class-info literal>> :> cls
        cls classoid? [
            #call obj-val node-value-info :> obj-info
            #call #call out-d>> first node-value-info literal>> :> result
            obj-info literal?>> [
                obj-info literal>> cls result add-depends-on-instance-predicate
            ] [
                obj-info class>> cls result add-depends-on-class-predicate
            ] if
        ] when
    ] when ;

: record-folding ( #call -- )
    {
        { [ dup word>> predicate? ] [ record-predicate-folding ] }
        { [ dup word>> \ instance? eq? ] [ record-instance?-folding ] }
        [ word>> +definition+ depends-on ]
    } cond ;

: cleanup-folding ( #call -- nodes )
    [ (cleanup-folding) ] [ record-folding ] bi ;

! Method inlining
:: add-math-method-dependency ( #call -- )
    #call in-d>> [| val |
        #call val node-value-info class>> :> cls
        cls normalize-math-class :> norm
        cls norm eq? [ cls norm t add-depends-on-class-predicate ] unless
    ] each ;

: add-method-dependency ( #call -- )
    dup method>> word? [
        [ [ class>> ] [ word>> ] bi add-depends-on-generic ]
        [ [ class>> ] [ word>> ] [ method>> ] tri add-depends-on-method ]
        bi
    ] [
        dup word>> math-generic? [ add-math-method-dependency ] [ drop ] if
    ] if ;

: record-inlining ( #call -- )
    dup method>>
    [ add-method-dependency ]
    [ word>> +definition+ depends-on ] if ;

: cleanup-inlining ( #call -- nodes )
    [ record-inlining ] [ body>> cleanup-tree ] bi ;

! Removing overflow checks
: (remove-overflow-check?) ( #call -- ? )
    dup out-d>> first node-value-info class>> fixnum class<= ;

: small-shift? ( #call -- ? )
    dup in-d>> second node-value-info interval>>
    cell-bits tag-bits get - [ neg ] keep [a,b] interval-subset? ;

: remove-overflow-check? ( #call -- ? )
    {
        {
            [ dup word>> \ fixnum-shift eq? ]
            [ [ (remove-overflow-check?) ] [ small-shift? ] bi and ]
        }
        { [ dup word>> no-overflow-variant ] [ (remove-overflow-check?) ] }
        [ drop f ]
    } cond ;

: remove-overflow-check ( #call -- #call )
    [ no-overflow-variant ] change-word cleanup-tree* ;

M: #call cleanup-tree*
    {
        { [ dup body>> ] [ cleanup-inlining ] }
        { [ dup cleanup-folding? ] [ cleanup-folding ] }
        { [ dup remove-overflow-check? ] [ remove-overflow-check ] }
        [ ]
    } cond ;

: delete-unreachable-branches ( #branch -- )
    dup live-branches>> '[
        _
        [ [ [ drop ] [ delete-nodes ] if ] 2each ]
        [ select-children ]
        2bi
    ] change-children drop ;

: fold-only-branch ( #branch -- node/nodes )
    dup live-children sift dup length {
        { 0 [ drop in-d>> <#drop> ] }
        { 1 [ first swap in-d>> <#drop> prefix ] }
        [ 2drop ]
    } case ;

SYMBOL: live-branches

: cleanup-children ( #branch -- )
    [ [ cleanup-tree ] map ] change-children drop ;

M: #branch cleanup-tree*
    {
        [ delete-unreachable-branches ]
        [ cleanup-children ]
        [ fold-only-branch ]
        [ live-branches>> live-branches set ]
    } cleave ;

: output-fs ( values -- nodes )
    [ f swap <#push> ] map ;

: eliminate-single-phi ( #phi -- node )
    [ phi-in-d>> first ] [ out-d>> ] bi over [ +bottom+ eq? ] all?
    [ [ drop ] [ output-fs ] bi* ]
    [ <#copy> ]
    if ;

: eliminate-phi ( #phi -- node )
    live-branches get sift length {
        { 0 [ out-d>> output-fs ] }
        { 1 [ eliminate-single-phi ] }
        [ drop ]
    } case ;

M: #phi cleanup-tree*
    ! Remove #phi function inputs which no longer exist.
    live-branches get
    [ '[ _ sift-children ] change-phi-in-d ]
    [ '[ _ sift-children ] change-phi-info-d ]
    [ '[ _ sift-children ] change-terminated ] tri
    eliminate-phi
    live-branches off ;

: >copy ( node -- #copy ) [ in-d>> ] [ out-d>> ] bi <#copy> ;

: flatten-recursive ( #recursive -- nodes )
    child>>
    unclip >copy prefix
    unclip-last >copy suffix ;

M: #recursive cleanup-tree*
    ! Inline bodies of #recursive blocks with no calls left.
    [ cleanup-tree ] change-child
    dup label>> calls>> empty? [ flatten-recursive ] when ;

M: #alien-callback cleanup-tree*
    [ cleanup-tree ] change-child ;

M: node cleanup-tree* ;
