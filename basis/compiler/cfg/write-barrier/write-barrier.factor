! Copyright (C) 2008, 2010 Slava Pestov, Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators
combinators.short-circuit compiler.cfg.instructions
compiler.cfg.predecessors compiler.cfg.rpo kernel layouts locals math
namespaces sequences sets ;
IN: compiler.cfg.write-barrier

! This pass must run after GC check insertion and scheduling.

SYMBOL: fresh-allocations

SYMBOL: mutated-objects

SYMBOL: marked-cards

SYMBOL: copies

: resolve-copy ( src -- dst )
    copies get ?at drop ;

GENERIC: eliminate-write-barrier ( insn -- ? )

: fresh-allocation ( vreg -- )
    fresh-allocations get adjoin ;

M: ##allot eliminate-write-barrier
    dst>> fresh-allocation t ;

: mutated-object ( vreg -- )
    resolve-copy mutated-objects get adjoin ;

M: ##set-slot eliminate-write-barrier
    obj>> mutated-object t ;

M: ##set-slot-imm eliminate-write-barrier
    obj>> mutated-object t ;

: needs-write-barrier? ( vreg -- ? )
    resolve-copy {
        [ fresh-allocations get in? not ]
        [ mutated-objects get in? ]
    } 1&& ;

: record-marked-card? ( key/f -- ? )
    [
        marked-cards get 2dup in?
        [ 2drop f ] [ adjoin t ] if
    ] [ t ] if* ;

:: dyn-barrier-key ( insn -- key/f )
    insn slot>> [
        insn src>> resolve-copy
        insn slot>> resolve-copy
        insn scale>>
        insn tag>>
        4array
    ] [ f ] if ;

:: imm-barrier-key ( insn -- key/f )
    insn slot>> integer? [
        insn src>> resolve-copy
        insn slot>> bootstrap-cells data-alignment get /i
        insn tag>>
        3array
    ] [ f ] if ;

M: ##write-barrier eliminate-write-barrier
    dup src>> needs-write-barrier?
    [ dyn-barrier-key record-marked-card? ] [ drop f ] if ;

M: ##write-barrier-imm eliminate-write-barrier
    dup src>> needs-write-barrier?
    [ imm-barrier-key record-marked-card? ] [ drop f ] if ;

: clear-gc-state ( -- )
    fresh-allocations get clear-set
    marked-cards get [ clear-set ] when* ;

M: gc-map-insn eliminate-write-barrier
    drop clear-gc-state t ;

M: ##alien-assembly eliminate-write-barrier
    drop clear-gc-state t ;

M: ##copy eliminate-write-barrier
    [ src>> resolve-copy ] [ dst>> ] bi copies get set-at t ;

M: insn eliminate-write-barrier drop t ;

: has-write-barrier? ( insns -- ? )
    [ dup ##write-barrier? [ drop t ] [ ##write-barrier-imm? ] if ] any? ;

: write-barriers-step ( insns -- insns' )
    dup has-write-barrier? [
        HS{ } clone fresh-allocations namespaces:set
        HS{ } clone mutated-objects namespaces:set
        HS{ } clone marked-cards namespaces:set
        H{ } clone copies namespaces:set
        [ eliminate-write-barrier ] filter!
    ] when ;

<PRIVATE

: cfg-has-write-barrier? ( cfg -- ? )
    post-order [ instructions>> has-write-barrier? ] any? ;

: intersect-fresh ( sets -- set )
    dup [ null? ] any? [ drop HS{ } clone ] [
        unclip clone [ intersect ] reduce
    ] if ;

: block-fresh-in ( bb fresh-outs -- set )
    over kill-block?>> [ 2drop HS{ } clone ] [
        [ predecessors>> ] dip
        over empty? [ 2drop HS{ } clone ] [
            '[ _ at ] map
            dup [ not ] any? [ drop HS{ } clone ] [ intersect-fresh ] if
        ] if
    ] if ;

: phi-fresh? ( ##phi fresh-outs -- ? )
    [ inputs>> ] dip '[
        [ _ at ] dip over [ resolve-copy swap in? ] [ 2drop f ] if
    ] assoc-all? ;

:: propagate-block-fresh ( insns fresh-outs -- )
    insns [| insn |
        {
            { [ insn ##phi? ] [ insn fresh-outs phi-fresh? [ insn dst>> fresh-allocation ] when ] }
            { [ insn ##allot? ] [ insn dst>> fresh-allocation ] }
            { [ insn ##copy? ] [ insn src>> resolve-copy insn dst>> copies get set-at ] }
            { [ insn gc-map-insn? ] [ clear-gc-state ] }
            { [ insn ##alien-assembly? ] [ clear-gc-state ] }
            [ ]
        } cond
    ] each ;

:: process-block ( bb fresh-outs -- )
    bb fresh-outs block-fresh-in fresh-allocations namespaces:set
    bb instructions>> dup has-write-barrier? [
        HS{ } clone mutated-objects namespaces:set
        HS{ } clone marked-cards namespaces:set
        [
            dup ##phi? [
                dup fresh-outs phi-fresh? [ dst>> fresh-allocation ] [ drop ] if t
            ] [ eliminate-write-barrier ] if
        ] filter! drop
    ] [
        f marked-cards namespaces:set
        fresh-outs propagate-block-fresh
    ] if
    bb kill-block?>> [ HS{ } ] [ fresh-allocations get ] if
    bb fresh-outs set-at ;

PRIVATE>

:: eliminate-write-barriers ( cfg -- )
    cfg cfg-has-write-barrier? [
        cfg needs-predecessors
        H{ } clone :> fresh-outs
        H{ } clone copies namespaces:set
        cfg reverse-post-order [ fresh-outs process-block ] each
    ] when ;
