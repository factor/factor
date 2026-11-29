! Copyright (C) 2009 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors combinators combinators.short-circuit
compiler.cfg compiler.cfg.predecessors compiler.cfg.rpo
compiler.cfg.utilities kernel namespaces sequences ;
IN: compiler.cfg.block-joining

: join-block? ( bb -- ? )
    {
        [ kill-block?>> not ]
        [ predecessors>> length 1 = ]
        [ predecessor kill-block?>> not ]
        [ predecessor successors>> length 1 = ]
        [ [ predecessor ] keep back-edge? not ]
    } 1&& ;

: join-instructions ( bb pred -- )
    [ instructions>> ] bi@ dup pop* push-all ;

: update-successors ( bb pred -- )
    [ successors>> ] dip successors<< ;

: join-block ( bb pred -- )
    [ join-instructions ] [ update-successors ] 2bi ;

SYMBOL: blocks-joined?

: join-blocks ( cfg -- )
    blocks-joined? off
    dup needs-predecessors
    dup post-order [
        dup join-block? [
            blocks-joined? on
            dup predecessor join-block
        ] [ drop ] if
    ] each
    blocks-joined? get
    [ [ cfg-changed ] [ predecessors-changed ] bi ] [ drop ] if ;
