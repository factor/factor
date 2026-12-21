! Copyright (C) 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs byte-arrays combinators
compiler.cfg compiler.cfg.instructions
compiler.cfg.loop-detection compiler.cfg.registers
compiler.cfg.representations.coalescing
compiler.cfg.representations.preferred compiler.cfg.rpo
compiler.cfg.utilities compiler.utilities cpu.architecture
compiler.cfg.value-numbering.folding
disjoint-sets fry kernel locals math math.functions namespaces
sequences sequences.private sets ;
IN: compiler.cfg.representations.selection

SYMBOL: tagged-vregs

SYMBOL: vreg-reps

: handle-def ( vreg rep -- )
    swap vreg>scc vreg-reps get
    [ [ intersect ] when* ] change-at ;

: handle-use ( vreg rep -- )
    int-rep eq? [ drop ] [ vreg>scc tagged-vregs get adjoin ] if ;

GENERIC: (collect-vreg-reps) ( insn -- )

M: ##load-reference (collect-vreg-reps)
    [ dst>> ] [ obj>> ] bi {
        { [ dup float? ] [
            ! An inexact single must be narrowed at runtime, rather than
            ! rounded while the code generator writes its literal pool.
            exact-single? [ { float-rep double-rep } ] [ { double-rep } ] if
        ] }
        { [ dup byte-array? ] [ drop vector-reps ] }
        [ drop { } ]
    } cond handle-def ;

M: ##copy (collect-vreg-reps)
    dup dst>> proven-rep-of [
        [ dst>> ] dip { tagged-rep } swap suffix handle-def
    ] [ drop ] if* ;

M: vreg-insn (collect-vreg-reps)
    [ [ handle-use ] each-use-rep ]
    [
        [
            over proven-rep-of [
                over tagged-rep? [ 2array ] [ drop 1array ] if
            ] [ 1array ] if* handle-def
        ] each-def-rep
    ]
    [ [ 1array handle-def ] each-temp-rep ]
    tri ;

M: insn (collect-vreg-reps) drop ;

: collect-vreg-reps ( cfg -- )
    H{ } clone vreg-reps namespaces:set
    HS{ } clone tagged-vregs namespaces:set
    [ [ (collect-vreg-reps) ] each-non-phi ] each-basic-block ;

SYMBOL: possibilities

: possible-reps ( vreg reps -- vreg reps )
    { tagged-rep } union
    2dup [ tagged-vregs get in? not ] [ { tagged-rep } = ] bi* and
    [ drop { tagged-rep int-rep } ] when ;

: compute-possibilities ( cfg -- )
    collect-vreg-reps
    vreg-reps get [ possible-reps ] assoc-map possibilities namespaces:set ;

! For every vreg, compute the cost of keeping it in every possible
! representation.

SYMBOL: costs

! Opt in until whole-compiler and runtime measurements establish the cost
! of this more accurate model. Representation possibilities are unchanged.
SYMBOL: conversion-aware-representation-costs?
conversion-aware-representation-costs? [ t ] initialize
SYMBOL: costed-use-conversions

SYMBOL: block-weight

: init-costs ( -- )
    f block-weight namespaces:set
    possibilities get [
        dup length 1 = [ drop f ] [ [ 0 ] H{ } map>assoc ] if
    ] assoc-map costs namespaces:set ;

: current-block-weight ( -- n )
    block-weight get [ current-loop-nesting 10^ ] unless* ; inline

:: increase-costs ( vreg preferred factor -- )
    vreg vreg>scc :> scc
    scc possibilities get at :> reps
    reps length 1 > [
        scc costs get at :> cost-table
        current-block-weight factor * :> delta
        reps [| rep |
            rep preferred eq? [
                rep cost-table [ delta + ] change-at
            ] unless
        ] each
    ] when ; inline

UNION: inert-tag-untag-insn
    ##add
    ##sub
    ##and
    ##or
    ##xor
    ##min
    ##max ;

UNION: inert-arithmetic-tag-untag-insn
    ##add-imm
    ##sub-imm ;

UNION: inert-bitwise-tag-untag-insn
    ##and-imm
    ##or-imm
    ##xor-imm ;

UNION: peephole-optimizable
    ##load-integer
    ##load-reference
    ##neg
    ##not
    inert-tag-untag-insn
    inert-arithmetic-tag-untag-insn
    inert-bitwise-tag-untag-insn
    ##mul-imm
    ##shl-imm
    ##shr-imm
    ##sar-imm
    ##compare-integer-imm
    ##compare-integer
    ##compare-integer-imm-branch
    ##compare-integer-branch
    ##test-imm
    ##test
    ##test-imm-branch
    ##test-branch
    ##bit-count ;

GENERIC: compute-insn-costs ( insn -- )

M: insn compute-insn-costs drop ;

M: vreg-insn compute-insn-costs
    dup peephole-optimizable? 2 5 ? '[ _ increase-costs ] each-rep ;

:: compute-shared-use-cost ( vreg required -- )
    ! insert-conversions caches an alternative by original vreg and required
    ! representation, and clears that cache at each basic-block boundary.
    ! Match that key, not the phi/copy component: distinct definitions need
    ! distinct conversions even when they must share a representation.
    vreg required 2array costed-use-conversions get ?adjoin
    [ vreg required 5 increase-costs ] when ;

GENERIC: compute-shared-conversion-costs ( insn -- )

M: insn compute-shared-conversion-costs compute-insn-costs ;

! Copies bypass conversion insertion, unlike ordinary vreg instructions.
! Retain their existing cost treatment; do not claim cache sharing here.
: allocating-rep? ( rep -- ? )
    dup { float-rep double-rep } member-eq? [ drop t ] [ vector-rep? ] if ;

:: increase-def-costs ( vreg preferred factor -- )
    vreg vreg>scc :> scc
    scc possibilities get at :> reps
    reps length 1 > [
        scc costs get at :> cost-table
        current-block-weight :> weight
        reps [| rep |
            rep preferred eq? [
                weight
                rep tagged-rep? preferred allocating-rep? and 15 factor ? *
                rep cost-table [ + ] change-at
            ] unless
        ] each
    ] when ; inline

M: ##copy compute-shared-conversion-costs
    dup dst>> proven-rep-of [
        dst>> tagged-rep 5 increase-costs
    ] [ compute-insn-costs ] if ;

M: vreg-insn compute-shared-conversion-costs
    dup peephole-optimizable? [ compute-insn-costs ] [
        [ [ compute-shared-use-cost ] each-use-rep ]
        [ [ 5 increase-def-costs ] each-def-rep ]
        [ [ 5 increase-costs ] each-temp-rep ] tri
    ] if ;

: compute-block-costs ( bb -- )
    [ basic-block namespaces:set ]
    [ drop current-loop-nesting 10^ block-weight namespaces:set ]
    [ [ compute-insn-costs ] each-non-phi ] tri ;

: compute-shared-block-costs ( bb -- )
    costed-use-conversions get clear-set
    [ basic-block namespaces:set ]
    [ drop current-loop-nesting 10^ block-weight namespaces:set ]
    [ [ compute-shared-conversion-costs ] each-non-phi ] tri ;

: compute-costs ( cfg -- )
    init-costs
    conversion-aware-representation-costs? get [
        HS{ } clone costed-use-conversions namespaces:set
        [ compute-shared-block-costs ] each-basic-block
    ] [ [ compute-block-costs ] each-basic-block ] if ;

:: minimize-costs ( costs -- representations )
    possibilities get [| scc reps |
        scc
        reps length 1 = [
            reps first
        ] [
            scc costs at >alist alist-min first-unsafe
        ] if
    ] assoc-map ;

: compute-representations ( cfg -- )
    compute-costs costs get minimize-costs
    [ components get [ disjoint-set-members ] keep ] dip
    '[ dup _ representative _ at ] H{ } map>assoc
    representations namespaces:set ;
