! Copyright (C) 2026 Factor authors.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs compiler.cfg compiler.cfg.def-use
compiler.cfg.instructions compiler.cfg.rpo kernel locals
sequences ;
IN: compiler.cfg.multiply-negate

:: fuse-negated-product ( insn block-defs use-counts -- insn' )
    insn ##neg? [
        insn src>> :> product
        product block-defs at :> multiply
        multiply ##mul? product use-counts at 1 = and [
            insn dst>> multiply src1>> multiply src2>> ##mneg new-insn
        ] [ insn ] if
    ] [ insn ] if ;

! Run after copy propagation while the CFG is still in SSA form. Counting
! uses across every block prevents duplicating a multiply used elsewhere,
! and restricting fusion to the same basic block avoids sinking a pre-loop
! multiply into a loop. The following DCE pass removes the unused multiply.
:: fuse-multiply-negate ( cfg -- )
    cfg post-order :> blocks
    blocks [ instructions>> [ ##neg? ] any? ] any? [
        H{ } clone :> use-counts
        blocks [ instructions>> [
            uses-vregs [ use-counts inc-at ] each
        ] each ] each
        cfg [| insns |
            insns [ ##neg? ] any? [
                H{ } clone :> block-defs
                insns [| insn |
                    insn ##mul? [ insn dst>> [ insn ] dip block-defs set-at ] when
                    insn block-defs use-counts fuse-negated-product
                ] map
            ] [ insns ] if
        ] simple-optimization
    ] when ;
