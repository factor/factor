! Copyright (C) 2011 Alex Vondrak, 2026 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs compiler.cfg
compiler.cfg.dataflow-analysis compiler.cfg.def-use
compiler.cfg.dominance compiler.cfg.instructions
compiler.cfg.predecessors compiler.cfg.rpo
compiler.cfg.utilities compiler.cfg.value-numbering.expressions
compiler.cfg.value-numbering.graph compiler.utilities grouping
hashtables kernel locals math namespaces sequences
sequences.private sorting ;
IN: compiler.cfg.value-numbering.global

! Adapted from compiler.cfg.gvn. Numbering analyzes a fixed instruction
! stream; rewrites, fresh registers and edge changes belong to the local
! simplifier, outside this fixed point.
!
! foldable-insn is a local CSE contract, not a global effect contract.
! In particular, FP state, mutable memory and derived pointers require
! more than congruent inputs before an operation can be reused globally.
UNION: global-value-insn
    ##load-integer ##load-reference
    ##add ##add-imm ##sub ##sub-imm ##mul ##mul-imm
    ##and ##and-imm ##or ##or-imm ##xor ##xor-imm
    ##shl ##shl-imm ##shr ##shr-imm ##sar ##sar-imm
    ##min ##max ##neg ##not
    ##compare-integer ##compare-integer-imm ##test ##test-imm ;

<PRIVATE

SYMBOLS: numbering-changed? eliminated? congruence-classes candidate-vns
    def-locations has-kill-blocks? ;

: set-global-vn ( vn vreg -- )
    vregs>vns get maybe-set-at [ numbering-changed? on ] when ;

:: number-expression ( insn expr -- )
    insn dst>> :> dst
    expr exprs>vns get [ drop dst ] cache dst set-global-vn ;

GENERIC: number-insn ( insn -- )

M: insn number-insn
    defs-vregs [ dup set-global-vn ] each ;

M: global-value-insn number-insn
    dup >expr number-expression ;

M: ##copy number-insn
    [ src>> vreg>vn ] [ dst>> ] bi set-global-vn ;

: phi-expression ( insn -- expr )
    ! Values alone lose the association with predecessor edges. Sort by
    ! predecessor number to make the key independent of hash iteration.
    inputs>> >alist [ first-unsafe number>> ] sort-by
    [ second-unsafe vreg>vn ] map
    basic-block get 2array ;

M: ##phi number-insn
    dup inputs>> values [ vreg>vn ] map sift
    dup all-equal? [
        [ dst>> ] [ ?first ] bi* swap set-global-vn
    ] [ drop dup phi-expression number-expression ] if ;

: numbering-iteration ( cfg -- )
    exprs>vns get clear-assoc
    [ [ number-insn ] each ] simple-analysis ;

: determine-value-numbers ( cfg -- )
    init-value-graph
    dup [
        [ defs-vregs [ f swap vregs>vns get set-at ] each ] each
    ] simple-analysis
    '[
        numbering-changed? off
        _ numbering-iteration
        numbering-changed? get
    ] loop ;

: compute-congruence-classes ( -- )
    H{ } clone [
        '[ _ push-at ] vregs>vns get swap assoc-each
    ] keep congruence-classes set ;

: elimination-candidate? ( insn -- ? )
    dup ##phi? [ drop t ] [
        dup global-value-insn?
        swap dup ##load-integer? swap ##load-reference? or not and
    ] if ;

:: compute-candidates ( cfg -- )
    H{ } clone :> counts
    H{ } clone :> candidates
    cfg [
        [| insn |
            insn elimination-candidate? [
                insn dst>> vreg>vn :> vn
                vn [
                    vn counts inc-at
                    insn ##phi? [
                        vn congruence-classes get at length 1 >
                        [ vn vn candidates set-at ] when
                    ] when
                ] when
            ] when
        ] each
    ] simple-analysis
    counts [| vn count |
        count 1 > [ vn vn candidates set-at ] when
    ] assoc-each
    candidates candidate-vns set ;

: candidate-vreg? ( vreg -- ? )
    vreg>vn candidate-vns get key? ;

: defined ( bb -- vregs )
    instructions>> [ defs-vregs ] map concat
    [ candidate-vreg? ] filter unique ;

FORWARD-ANALYSIS: available

M: available transfer-set drop defined assoc-union ;

:: record-candidate-defs ( cfg -- )
    H{ } clone :> locs
    candidate-vns get :> cands
    cfg reverse-post-order [| bb |
        bb instructions>> [| insn idx |
            insn defs-vregs [| vreg |
                vreg vreg>vn cands key? [
                    bb idx 2array vreg locs set-at
                ] when
            ] each
        ] each-index
    ] each
    locs def-locations set ;

:: candidate-available? ( vreg cur-bb cur-idx -- ? )
    vreg def-locations get at [| loc |
        loc first2 :> ( def-bb def-idx )
        def-bb cur-bb eq? [
            def-idx cur-idx <
        ] [
            cur-bb kill-block?>> [ f ] [
                has-kill-blocks? get [
                    vreg cur-bb available-in key?
                ] [
                    def-bb cur-bb dominates?
                ] if
            ] if
        ] if
    ] [ f ] if* ;

:: available-representative ( vreg cur-bb cur-idx -- vreg/f )
    vreg candidate-vreg? [
        f :> best!
        vreg vreg>vn congruence-classes get at [| cand |
            cand cur-bb cur-idx candidate-available? [
                best [ cand < [ cand best! ] unless ] [ cand best! ] if*
            ] when
        ] each
        best
    ] [ f ] if ;

GENERIC: eliminate-insn ( cur-bb cur-idx insn -- insn' )

M: insn eliminate-insn [ 2drop ] dip ;

:: eliminate-congruent ( cur-bb cur-idx insn -- insn' )
    insn dst>> cur-bb cur-idx available-representative [
        insn dst>> swap <copy> eliminated? on
    ] [ insn ] if* ;

M: global-value-insn eliminate-insn eliminate-congruent ;

! Number literals to recognize congruent calculations, but keep their loads
! near their uses. Extending a literal's live range can cause spills while
! saving nothing after immediate folding and dead-code elimination.
M: ##load-integer eliminate-insn [ 2drop ] dip ;
M: ##load-reference eliminate-insn [ 2drop ] dip ;
M: ##phi eliminate-insn eliminate-congruent ;

:: eliminate-block ( bb -- )
    bb instructions>> [| insn idx |
        bb idx insn eliminate-insn
    ] map-index
    ! Redundant phis become copies. Keep surviving phis at block entry,
    ! so predecessor maintenance never misses one behind a copy.
    [ ##phi? ] partition append bb instructions<< ;

PRIVATE>

: global-value-numbering ( cfg -- changed? )
    dup post-order length 1 <= [ drop f ] [
        dup needs-predecessors
        dup post-order [ kill-block?>> ] any?
        [ dup needs-dominance ] unless
        [
            dup determine-value-numbers
            compute-congruence-classes
            dup compute-candidates
            ! Most SSA values cannot eliminate another calculation. Do not
            ! propagate them through availability analysis.
            candidate-vns get assoc-empty? [ drop f ] [
                dup record-candidate-defs
                dup post-order [ kill-block?>> ] any?
                dup has-kill-blocks? set
                [ dup compute-available-sets ] when
                eliminated? off
                reverse-post-order [ eliminate-block ] each
                eliminated? get
            ] if
        ] with-scope
    ] if ;
