! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors combinators.short-circuit compiler.cfg
compiler.cfg.instructions compiler.cfg.rpo
compiler.cfg.utilities kernel namespaces sequences vectors ;
IN: compiler.cfg.useless-conditionals

: delete-conditional? ( bb -- ? )
    {
        [
            instructions>> last {
                [ ##compare-branch? ]
                [ ##compare-imm-branch? ]
                [ ##compare-integer-branch? ]
                [ ##compare-integer-imm-branch? ]
                [ ##compare-float-ordered-branch? ]
                [ ##compare-float-unordered-branch? ]
                [ ##test-branch? ]
                [ ##test-imm-branch? ]
                [ ##test-vector-branch? ]
            } 1||
        ]
        [ successors>> first2 [ skip-empty-blocks ] bi@ eq? ]
    } 1&& ;

: delete-conditional ( bb -- )
    [ first skip-empty-blocks 1vector ] change-successors
    instructions>> [ pop* ] [ [ ##branch new-insn ] dip push ] bi ;

SYMBOL: conditionals-changed?

: delete-useless-conditionals ( cfg -- )
    conditionals-changed? off
    dup [
        dup delete-conditional? [
            conditionals-changed? on
            delete-conditional
        ] [ drop ] if
    ] each-basic-block
    conditionals-changed? get
    [ [ cfg-changed ] [ predecessors-changed ] bi ] [ drop ] if ;
