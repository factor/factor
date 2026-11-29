! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs compiler.cfg compiler.cfg.copy-prop compiler.cfg.def-use
compiler.cfg.instructions compiler.cfg.predecessors compiler.cfg.rpo
compiler.cfg.value-numbering.global
compiler.cfg.utilities kernel locals namespaces sequences
vectors ;

USE: compiler.cfg.value-numbering.alien
USE: compiler.cfg.value-numbering.comparisons
USE: compiler.cfg.value-numbering.expressions
USE: compiler.cfg.value-numbering.folding
USE: compiler.cfg.value-numbering.graph
USE: compiler.cfg.value-numbering.math
USE: compiler.cfg.value-numbering.misc
USE: compiler.cfg.value-numbering.rewrite
USE: compiler.cfg.value-numbering.slots

IN: compiler.cfg.value-numbering

GENERIC: process-instruction ( insn -- insn' )

: remember-constant ( insn dst -- )
    over literal-insn? constant-instructions get and
    [ constant-instructions get set-at ] [ 2drop ] if ;

: redundant-instruction ( insn vn -- insn' )
    [ dst>> ] dip [ swap set-vn ] [ <copy> ] 2bi ;

:: useful-instruction ( insn expr -- insn' )
    insn dst>> :> vn
    vn vn vregs>vns get set-at
    vn expr exprs>vns get set-at
    insn vn vns>insns get set-at
    insn ;

: check-redundancy ( insn -- insn' )
    dup >expr
    [ exprs>vns get at ] [ redundant-instruction ] [ useful-instruction ] ?if ;

M: insn process-instruction
    [ rewrite ] [ process-instruction ] ?when ;

M: foldable-insn process-instruction
    [ rewrite ]
    [ process-instruction ]
    [ dup defs-vregs length 1 = [ check-redundancy ] when ] ?if ;

M: ##copy process-instruction
    dup [ src>> vreg>insn ] [ dst>> ] bi remember-constant
    dup [ src>> vreg>vn ] [ dst>> ] bi set-vn ;

M: ##load-integer process-instruction
    dup dup dst>> remember-constant call-next-method ;

M: ##load-reference process-instruction
    dup dup dst>> remember-constant call-next-method ;

M: array process-instruction
    [ process-instruction ] map ;

: push-insn/insns ( insn/seq vec -- )
    over array? [ [ push-insn/insns ] curry each ] [ push ] if ;

: value-numbering-step ( insns -- insns' )
    vregs>vns get [ reset-value-graph ] [ init-value-graph ] if
    dup dup length <vector> [
        '[ process-instruction _ push-insn/insns ] each
    ] keep swap like ;

: local-value-numbering ( cfg -- )
    init-value-graph
    H{ } clone constant-instructions [
        branch-folded? off
        dup [ value-numbering-step ] simple-optimization
        branch-folded? get
    ] with-variable [
        [ cfg-changed ]
        [ dup predecessors-changed needs-predecessors ] bi
    ] [ drop ] if ;

! Keep global reuse opt-in until representative workloads justify its
! compile-time cost. Local simplification remains the shared rewrite layer.
SYMBOL: global-value-numbering?

: value-numbering ( cfg -- )
    dup local-value-numbering
    global-value-numbering? get [
        dup global-value-numbering [
            [ copy-propagation ] [ local-value-numbering ] bi
        ] [ drop ] if
    ] [ drop ] if ;
