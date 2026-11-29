USING: accessors assocs combinators.short-circuit
compiler.cfg.instructions compiler.cfg.registers
compiler.cfg.rpo compiler.cfg.stacks compiler.cfg.stacks.padding
kernel locals math sequences vectors ;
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

: clear-uninitialized ( cfg -- )
    dup cfg-has-positive-inc? [
        [ trace-clearing-stack-state ] keep [
            [ visit-insns ] change-instructions drop
        ] with each-basic-block
    ] [ drop ] if ;
