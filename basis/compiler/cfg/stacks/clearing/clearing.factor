USING: accessors assocs combinators.short-circuit
compiler.cfg.instructions compiler.cfg.loop-detection
compiler.cfg.registers compiler.cfg.rpo compiler.cfg.stacks
compiler.cfg.stacks.padding kernel locals math sequences
vectors ;
IN: compiler.cfg.stacks.clearing

: state>clears ( state -- clears )
    [ second ] map { ds-loc rs-loc } [ swap create-locs ] 2map concat
    [ f ##clear boa ] map ;

: dangerous-insn? ( state insn -- ? )
    {
        [ { [ nip ##peek? ] [ underflowable-peek? ] } 2&& ]
        [ gc-map-insn? ]
    } 1|| ;

: clearing-insns ( assoc insn -- insns' )
    dup dup ##peek? [ drop t ] [ gc-map-insn? ] if [
        [ insn#>> of ] keep
        [ dangerous-insn? ]
        [ drop state>clears ]
        [ 2drop { } ] 2if
    ] [ 2drop { } ] if ;

:: visit-insns ( assoc insns -- insns' )
    insns [| insn | assoc insn clearing-insns empty? ] all? [
        insns
    ] [
        insns length V{ } new-resizable :> out
        insns [| insn |
            assoc insn clearing-insns out push-all
            insn out push
        ] each
        out
    ] if ;

: positive-inc? ( insn -- ? )
    dup ##inc? [ loc>> n>> 0 > ] [ drop f ] if ;

: cfg-has-positive-inc? ( cfg -- ? )
    post-order [ instructions>> [ positive-inc? ] any? ] any? ;

: loop-has-dangerous? ( cfg -- ? )
    post-order [
        dup loop-nesting-at 0 > [
            instructions>> [ dup gc-map-insn? [ drop t ] [ ##peek? ] if ] any?
        ] [ drop f ] if
    ] any? ;

: loop-entry-block? ( bb -- ? )
    dup kill-block?>> [ drop f ] [
        dup instructions>> empty? [ drop f ] [
            [ loop-nesting-at ] [ successors>> ] bi
            [ loop-nesting-at < ] with any?
        ] if
    ] if ;

:: insert-before-terminator ( clears insns -- )
    insns pop :> term
    clears insns push-all
    term insns push ;

:: hoist-loop-clears ( cfg -- hoisted? )
    cfg needs-loops
    cfg loop-has-dangerous? [
        f :> hoisted?!
        cfg post-order [| bb |
            bb loop-entry-block? [
                bb padding-out state>clears :> clears
                clears empty? [
                    clears bb instructions>> insert-before-terminator
                    t hoisted?!
                ] unless
            ] when
        ] each
        hoisted?
    ] [ f ] if ;

: clear-uninitialized ( cfg -- )
    dup cfg-has-positive-inc? [
        dup trace-clearing-stack-state
        over hoist-loop-clears [
            drop dup trace-clearing-stack-state
        ] when
        swap [
            [ visit-insns ] change-instructions drop
        ] with each-basic-block
    ] [ drop ] if ;
