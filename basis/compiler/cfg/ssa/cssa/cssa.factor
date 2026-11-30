! Copyright (C) 2009, 2011 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs combinators.short-circuit compiler.cfg
compiler.cfg.instructions compiler.cfg.predecessors
compiler.cfg.registers compiler.cfg.rpo compiler.cfg.utilities
kernel make namespaces sequences ;
IN: compiler.cfg.ssa.cssa

SYMBOLS: edge-copies phi-copies ;

: init-copies ( bb -- )
    V{ } clone phi-copies set
    predecessors>> [ V{ } clone ] H{ } map>assoc edge-copies set ;

:: convert-operand ( src pred rep -- dst )
    rep next-vreg-rep :> dst
    { dst src } pred edge-copies get at push
    dst ;

:: convert-phi ( insn preds -- )
    insn dst>> :> dst
    dst rep-of :> rep
    insn inputs>> :> inputs
    rep next-vreg-rep :> dst'

    { dst dst' } phi-copies get push
    dst' insn dst<<

    preds [| pred |
        pred inputs [ pred rep convert-operand ] change-at
    ] each ;

:: insert-edge-copies ( from to copies -- )
    from to copies [ ##parallel-copy, ##branch, ] { } make
    (insert-basic-block) :> bb
    to [
        [ [ [ dup from eq? [ drop bb ] when ] dip ] assoc-map ] change-inputs drop
    ] each-phi ;

: insert-all-edge-copies ( bb -- )
    [ edge-copies get ] dip '[
        [ drop ] [ [ _ ] dip insert-edge-copies ] if-empty
    ] assoc-each ;

: phi-copy-insn ( copies -- insn )
    f \ ##parallel-copy boa ;

: end-of-phis ( insns -- i )
    { [ [ ##phi? not ] find drop ] [ length ] } 1|| ;

: insert-phi-copies ( bb -- )
    [
        [
            [ drop phi-copies get phi-copy-insn ]
            [ end-of-phis ]
            [ ] tri insert-nth
        ] change-instructions drop
    ] if-has-phis ;

: insert-copies ( bb -- )
    [ insert-all-edge-copies ] [ insert-phi-copies ] bi ;

SYMBOL: cssa-changed?

: convert-phis ( bb -- )
    dup has-phis? [
        cssa-changed? on
        [ init-copies ]
        [ dup predecessors>> '[ _ convert-phi ] each-phi ]
        [ insert-copies ]
        tri
    ] [ drop ] if ;

: construct-cssa ( cfg -- )
    cssa-changed? off
    [ needs-predecessors ]
    [ [ convert-phis ] each-basic-block ]
    [ cssa-changed? get [ cfg-changed ] [ drop ] if ] tri ;
