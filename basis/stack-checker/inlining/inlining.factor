! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays effects fry hints kernel locals math
math.order namespaces sequences stack-checker.backend
stack-checker.dependencies stack-checker.errors
stack-checker.known-words stack-checker.recursive-state
stack-checker.row-polymorphism stack-checker.state
stack-checker.values stack-checker.visitor vectors words ;
IN: stack-checker.inlining

! Code to handle inline words. Much of the complexity stems from
! having to handle recursive inline words.

: infer-inline-word-def ( word label -- )
    [ drop specialized-def ] [ add-inline-word ] 2bi infer-quot ;

TUPLE: inline-recursive < identity-tuple
id
word
effect-scope
enter-out enter-recursive
return calls
fixed-point
introductions
loop?
checked-prefix?
pessimistic? ;

: inlined-block? ( word -- ? ) "inlined-block" word-prop ;

: <inline-recursive> ( word -- label )
    inline-recursive new
        gensym dup t "inlined-block" set-word-prop >>id
        swap >>word
        effect-scope get >>effect-scope ;

: make-copies ( values effect-in -- values' )
    [ length cut* ] keep
    [ ?quotation-effect [ copy-value ] [ drop <value> ] if ] 2map
    [ length make-values ] dip append ;

:: prepare-stack ( word -- enter-in enter-out )
    word required-stack-effect in>> :> ins
    ins length ensure-d drop
    meta-d :> d
    d clone d ins make-copies ;

:: emit-enter-recursive ( enter-in enter-out label -- )
    label current-recursive set
    label enter-out >>enter-out drop
    label enter-in enter-out #enter-recursive,
    enter-out >vector (meta-d) set
    enter-out length inner-d-index set ;

: entry-stack-height ( label -- stack )
    enter-out>> length ;

:: check-return ( word label -- )
    current-stack-height label entry-stack-height - :> height
    word stack-height height = [
        terminated? get [
            label word>> height
            unbalanced-recursion-error
        ] unless
    ] unless ;

: end-recursive-word ( word label -- )
    [ check-return ]
    [ meta-d dup copy-values dup (meta-d) set #return-recursive, ]
    bi ;

: recursive-word-inputs ( label -- n )
    entry-stack-height input-count get + ;

:: (inline-recursive-word) ( word pessimistic? -- enter-in label in out visitor inner-d terminated? )
    word prepare-stack :> ( enter-in enter-out )
    enter-in
    [
        init-inference
        nest-visitor

        word <inline-recursive> pessimistic? >>pessimistic? :> label
        enter-in enter-out label emit-enter-recursive
        word label infer-inline-word-def
        word label end-recursive-word

        label
        label recursive-word-inputs
        meta-d
        stack-visitor get
        inner-d-index get
        terminated? get
    ] with-scope ;

:: preserve-recursive-prefix ( enter-in out n -- )
    enter-in out [ length ] bi@ min n min :> n'
    enter-in n' head out n' head
    [ [ known ] dip set-known ] 2each ;

:: prefix-assumption-violated? ( word label in inner-d -- ? )
    label checked-prefix?>> [
        label entry-stack-height :> entry-h
        word required-stack-effect in>> length :> in-len
        in entry-h >
        inner-d entry-h in-len - < or
    ] [ f ] if ;

:: inline-recursive-word ( word -- )
    word f (inline-recursive-word) :> ( enter-in! label! in! out! visitor! inner-d! term?! )
    word label in inner-d prefix-assumption-violated? [
        word t (inline-recursive-word)
        term?! inner-d! visitor! out! in! label! enter-in!
    ] when
    enter-in out inner-d preserve-recursive-prefix
    ! The recursive node carries the entire stack through its SSA inputs,
    ! but only the prefix reached by its body belongs to its effect.
    inner-d inner-d-index get min :> final-inner-d
    label in consume-d out output-d visitor #recursive,
    final-inner-d inner-d-index set
    term? [ terminate ] when ;

: check-call-height ( label -- )
    dup entry-stack-height current-stack-height > [
        word>> diverging-recursion-error
    ] [ drop ] if ;

: trim-stack ( label seq -- stack )
    swap word>> required-stack-effect in>> length tail* ;

: call-site-stack ( label -- stack )
    meta-d trim-stack ;

: trimmed-enter-out ( label -- stack )
    dup enter-out>> trim-stack ;

GENERIC: (undeclared-known) ( value -- known )
M: object (undeclared-known) ;
M: declared-effect (undeclared-known) known>> (undeclared-known) ;

: undeclared-known ( value -- known ) known (undeclared-known) ;

: check-call-site-stack ( label -- )
    [ ] [ call-site-stack ] [ trimmed-enter-out ] tri
    [ dup undeclared-known [ [ undeclared-known ] same? ] [ 2drop t ] if ] 2all?
    [ drop ] [ word>> inconsistent-recursive-call-error ] if ;

: check-call ( label -- )
    [ check-call-height ] [ check-call-site-stack ] bi ;

: adjust-stack-effect ( effect -- effect' )
    [
        [ in>> ] [ out>> ] bi meta-d length pick length [-]
        object <repetition> '[ _ prepend ] bi@
    ] [ terminated?>> ] bi
    <terminated-effect> ;

:: call-recursive-inline-word ( word label -- )
    word recursive? [
        word required-stack-effect :> effect
        effect in>> length ensure-d drop
        ! An outer recursive label or a new callback boundary can reach
        ! deeper accesses outside the body whose depth we are measuring.
        label current-recursive get eq?
        label effect-scope>> effect-scope get eq? and [
            inner-d-index get
        ] [
            label pessimistic?>> not effect in-var>> not and [
                label t >>checked-prefix? drop
                inner-d-index get
            ] [ f ] if
        ] if :> saved-inner-d
        effect adjust-stack-effect label
        [ check-call ] [ '[ _ #call-recursive, ] consume/produce ] bi
        saved-inner-d [ inner-d-index set ] when*
    ] [
        word undeclared-recursion-error
    ] if ;

: inline-word ( word -- )
    commit-literals
    dup +definition+ depends-on
    dup inline-recursive-label [
        call-recursive-inline-word
    ] [
        dup declare-input-effects
        dup recursive?
        [ inline-recursive-word ]
        [ dup infer-inline-word-def ]
        if
    ] if* ;

M: word apply-object
    dup inline? [ inline-word ] [ non-inline-word ] if ;

M: fry-word apply-object
    ! This is syntax in the containing quotation, including its lexical
    ! scope. An ordinary inline call would start a new retain stack.
    def>> [ apply-object terminated? get not ] all? drop ;
