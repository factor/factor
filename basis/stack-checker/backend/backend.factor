! Copyright (C) 2004, 2009 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators effects kernel locals math
math.order namespaces quotations sequences
stack-checker.dependencies stack-checker.errors
stack-checker.recursive-state stack-checker.state
stack-checker.values stack-checker.visitor vectors words ;
IN: stack-checker.backend

: push-d ( obj -- ) meta-d push ;

:: introduce-values ( values -- )
    known-values get :> kv
    values [ input-parameter swap kv set-at ] each
    values length input-count +@
    stack-visitor get [ values #introduce, ] when ;

: update-inner-d ( new -- )
    inner-d-index get min inner-d-index set ;

: pop-d ( -- obj )
    meta-d [
        <value>
        input-parameter over set-known
        1 input-count +@
        stack-visitor get [ dup 1array #introduce, ] when
    ] [
        [ pop ] [ length update-inner-d ] bi
    ] if-empty ;

: peek-d ( -- obj )
    meta-d dup empty? [
        drop
        <value>
        input-parameter over set-known
        1 input-count +@
        stack-visitor get [ dup 1array #introduce, ] when
        dup (meta-d) get push
    ] [
        [ last ] [ length 1 - update-inner-d ] bi
    ] if ;

: make-values ( n -- values )
    [ <value> ] replicate ;

:: ensure-d ( n -- values )
    meta-d :> d
    d length :> len
    n len > [
        len 0 = [
            n make-values :> introduced
            introduced introduce-values
            introduced d push-all
        ] [
            d >array :> existing
            n len - make-values :> introduced
            introduced introduce-values
            d delete-all
            introduced d push-all
            existing d push-all
        ] if
        0 update-inner-d
        d clone
    ] [
        len n - :> start
        start update-inner-d
        d start tail
    ] if ;

: shorten-by ( n seq -- )
    [ length swap - ] keep shorten ; inline

: shorten-d ( n -- )
    dup 0 = [ drop ] [
        meta-d [ shorten-by ] [ length update-inner-d ] bi
    ] if ;

:: consume-d ( n -- seq )
    n 0 = [ { } ] [
        meta-d :> d
        d length :> len
        n len > [
            n len - make-values :> introduced
            introduced introduce-values
            0 update-inner-d
            len 0 = [
                introduced >vector
            ] [
                introduced d V{ } append-as
                d delete-all
            ] if
        ] [
            len n - :> start
            d start tail
            start d shorten
            start update-inner-d
        ] if
    ] if ;

:: consume-d-drop ( n -- )
    n 0 > [
        meta-d :> d
        d length :> len
        n len > [
            n len - input-count +@
            d delete-all
            0 update-inner-d
        ] [
            len n - :> start
            start d shorten
            start update-inner-d
        ] if
    ] when ;

: output-d ( values -- ) meta-d push-all ;

: produce-d ( n -- values )
    dup 0 = [ drop { } ] [ make-values dup meta-d push-all ] if ;

:: produce-d-drop ( n -- )
    n 0 > [
        meta-d :> d
        n [ <value> d push ] times
    ] when ;

: push-r ( obj -- ) meta-r push ;

: pop-r ( -- obj )
    meta-r [ too-many-r> ] [ pop ] if-empty ;

: consume-r ( n -- seq )
    meta-r 2dup length > [ too-many-r> ] when
    [ swap tail* ] [ shorten-by ] 2bi ;

: output-r ( seq -- ) meta-r push-all ;

: push-literal ( obj -- )
    literals get push ;

: pop-literal ( -- obj )
    literals get [
        pop-d
        stack-visitor get [ dup 1array #drop, ] when
        literal value>>
    ] [ pop ] if-empty ;

: literals-available? ( n -- literals ? )
    literals get 2dup length <= [
        [ swap tail* ] [ shorten-by ] 2bi t
    ] [
        2drop f f
    ] if ;

GENERIC: apply-object ( obj -- )

M: wrapper apply-object
    wrapped>> push-literal ;

M: object apply-object push-literal ;

: terminate ( -- )
    terminated? on
    stack-visitor get [ meta-d clone meta-r clone #terminate, ] when ;

: check->r ( -- )
    meta-r empty? [ too-many->r ] unless ;

: infer-quot-here ( quot -- )
    meta-r [
        V{ } clone (meta-r) set
        [ apply-object terminated? get not ] all?
        [ commit-literals check->r ] [ literals get delete-all ] if
    ] dip (meta-r) set ;

: infer-quot ( quot rstate -- )
    recursive-state get [
        recursive-state set
        infer-quot-here
    ] dip recursive-state set ;

: time-bomb-quot ( obj generic -- quot )
    [ literalize ] [ "default-method" word-prop ] bi* [ ] 2sequence ;

: time-bomb ( obj generic -- )
    time-bomb-quot infer-quot-here ;

: infer-literal-quot ( literal -- )
    dup recursive-quotation? [
        value>> recursive-quotation-error
    ] [
        dup value>> {
            { [ dup word? ] [
                1quotation
                swap [ recursion>> ] keep add-local-quotation
                infer-quot
            ] }
            { [ dup callable? ] [
                swap [ recursion>> ] keep add-local-quotation
                infer-quot
            ] }
            [ nip \ call time-bomb ]
        } cond
    ] if ;

: infer->r ( n -- )
    consume-d
    stack-visitor get [
        dup copy-values [ nip output-r ] [ #>r, ] 2bi
    ] [
        output-r
    ] if ;

: infer-r> ( n -- )
    consume-r
    stack-visitor get [
        dup copy-values [ nip output-d ] [ #r>, ] 2bi
    ] [
        output-d
    ] if ;

: consume/produce ( ..a effect quot: ( ..a inputs outputs -- ..b ) -- ..b )
    '[ [ in>> length consume-d ] [ out>> length produce-d ] bi @ ]
    [ terminated?>> [ terminate ] when ]
    bi ; inline

: apply-word/effect ( word effect -- )
    stack-visitor get [
        swap '[ _ #call, ] consume/produce
    ] [
        nip
        [ in>> length consume-d-drop ]
        [ out>> length produce-d-drop ]
        [ terminated?>> [ terminate ] when ]
        tri
    ] if ;

: end-infer ( -- )
    stack-visitor get [ meta-d clone #return, ] when ;

: required-stack-effect ( word -- effect )
    [ stack-effect ] [ missing-effect ] ?unless ;

: with-infer ( quot -- effect visitor )
    [
        init-inference
        <recursive-state> recursive-state set
        effect-scope off
        current-recursive off
        H{ } clone known-values set
        stack-visitor off
        call
        end-infer
        current-effect
        stack-visitor get
    ] with-scope ; inline

: ?quotation-effect ( in -- effect/f )
    dup pair? [ second [ effect? ] 1guard ] [ drop f ] if ;

:: record-known-undo ( value old-known -- )
    known-value-undo get [
        dup t eq? [ drop H{ } clone dup known-value-undo set ] when
        value over key? [ drop ] [ [ old-known value ] dip set-at ] if
    ] when* ;

:: declare-effect-d ( word effect variables branches n -- )
    meta-d :> d
    d length :> d-length
    n d-length < [
        d-length 1 - n - d nth :> value
        value known :> known
        value known record-known-undo
        known word effect variables branches <declared-effect> :> known'
        known' value set-known
        known' branches push
    ] [ word unknown-macro-input ] if ;

:: declare-input-effects ( word -- )
    word stack-effect [
        in>> :> ins
        ins [ ?quotation-effect ] any? [
            H{ } clone :> variables
            V{ } clone :> branches
            ins <reversed> [| in n |
                in ?quotation-effect [| effect |
                    word effect variables branches n declare-effect-d
                ] when*
            ] each-index
        ] when
    ] when* ;
