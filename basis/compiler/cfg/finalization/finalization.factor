! Copyright (C) 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators compiler.cfg
compiler.cfg.build-stack-frame compiler.cfg.def-use
compiler.cfg.gc-checks compiler.cfg.instructions
compiler.cfg.register-allocation compiler.cfg.representations
compiler.cfg.rpo compiler.cfg.save-contexts
compiler.cfg.stacks.clearing compiler.cfg.utilities
compiler.cfg.write-barrier cpu.architecture kernel layouts
locals math ranges sequences system vectors ;
IN: compiler.cfg.finalization

<PRIVATE

: count-spill-slot ( obj counts -- )
    over spill-slot? [ [ n>> ] dip inc-at ] [ 2drop ] if ;

:: count-insn-spills ( insn counts -- )
    insn ##spill? [ insn dst>> counts count-spill-slot ] when
    insn ##reload? [ insn src>> counts count-spill-slot ] when
    insn defs-vregs [ counts count-spill-slot ] each
    insn uses-vregs [ counts count-spill-slot ] each
    insn temp-vregs [ counts count-spill-slot ] each
    insn gc-map-insn? [
        insn gc-map>> [
            [ gc-roots>> [ counts count-spill-slot ] each ]
            [ derived-roots>> [ [ counts count-spill-slot ] bi@ ] assoc-each ] bi
        ] when*
    ] when ;

: cfg-spill-counts ( cfg -- counts )
    H{ } clone [
        '[ instructions>> [ _ count-insn-spills ] each ] each-basic-block
    ] keep ;

: dec-spill-count ( slot counts -- n )
    [ n>> ] dip [ [ 1 - ] change-at ] 2keep at ;

: contiguous-spills-start ( out -- idx )
    dup length
    [ dup 0 > [ 2dup 1 - swap nth ##spill? ] [ f ] if ]
    [ 1 - ] while nip ;

:: forward-input-list ( inputs spill-map counts -- inputs' )
    inputs [| item |
        item first :> loc
        loc spill-slot? [
            loc n>> spill-map at [| pair |
                pair second item second = [
                    loc counts dec-spill-count drop
                    item clone pair first 0 pick set-nth
                ] [ item ] if
            ] [ item ] if*
        ] [ item ] if
    ] map ;

:: forward-call-inputs ( insn out counts -- )
    cpu arm.64? :> allow-multi?
    insn ##alien-invoke?
    insn ##alien-indirect? [ insn src>> spill-slot? ] [ f ] if or
    allow-multi? insn [ reg-inputs>> length 1 <= ] [ stack-inputs>> empty? ] bi and or and [
        out contiguous-spills-start :> start
        start out length < [
            H{ } clone :> spill-map
            start out length [a..b) [| k |
                k out nth :> sp
                sp [ src>> ] [ rep>> ] bi 2array
                sp dst>> n>> spill-map set-at
            ] each
            insn [ spill-map counts forward-input-list ] change-reg-inputs drop
            allow-multi? [
                insn [ spill-map counts forward-input-list ] change-stack-inputs drop
            ] when
            ! Remove any contiguous ##spill whose slot has no remaining readers.
            out length start - V{ } new-resizable :> kept
            start out length [a..b) [| k |
                k out nth :> sp
                sp dst>> n>> counts at 1 >
                [ sp kept push ]
                [ 0 sp dst>> n>> counts set-at ] if
            ] each
            start out set-length
            kept out push-all
        ] when
    ] when ;

:: forward-box/unbox-input ( insn out counts -- )
    out empty? not [
        out last :> prev
        prev ##spill? insn src>> spill-slot? and [
            prev dst>> insn src>> =
            prev rep>> insn ##unbox? [ tagged-rep ] [ insn rep>> ] if = and [
                prev src>> insn src<<
                prev dst>> counts dec-spill-count 1 <= [
                    out pop*
                    0 prev dst>> n>> counts set-at
                ] when
            ] when
        ] when
    ] when ;

:: forward-call-output ( insn next counts -- consumed? )
    insn alien-call-insn? next ##reload? and [
        insn reg-outputs>> dup length 1 = [
            first :> out-item
            out-item first :> out-loc
            out-loc spill-slot?
            out-loc next src>> = and
            out-item second next rep>> = and
            out-loc n>> counts at 2 = and [
                out-item clone next dst>> 0 pick set-nth 1array
                insn reg-outputs<<
                0 out-loc n>> counts set-at
                t
            ] [ f ] if
        ] [ drop f ] if
    ] [ f ] if ;

:: eliminate-block-clobber-spills ( bb counts -- )
    bb instructions>> :> insns
    insns length :> len
    len V{ } new-resizable :> out
    0 :> i!
    [ i len < ] [
        i insns nth :> insn
        {
            { [ insn ##alien-invoke? insn ##alien-indirect? or ] [
                insn out counts forward-call-inputs
            ] }
            { [ insn ##box? insn ##unbox? or ] [
                insn out counts forward-box/unbox-input
            ] }
            [ ]
        } cond
        insn out push
        i 1 + len < [
            insn i 1 + insns nth counts forward-call-output [
                i 2 + i!
            ] [
                i 1 + i!
            ] if
        ] [
            i 1 + i!
        ] if
    ] while
    out bb instructions<< ;

UNION: clobber-spill-insn ##alien-invoke ##alien-indirect ##alien-assembly ##box ##unbox ;

: block-has-clobber-spill? ( bb -- ? )
    instructions>> [ clobber-spill-insn? ] any? ;

: cfg-has-clobber-spill? ( cfg -- ? )
    cpu ppc? [ drop f ] [
        dup stack-frame>> [ spill-area-size>> 0 > ] [ f ] if*
        [ post-order [ block-has-clobber-spill? ] any? ] [ drop f ] if
    ] if ;

PRIVATE>

: eliminate-clobber-spills ( cfg -- )
    dup cfg-has-clobber-spill? [
        dup cfg-spill-counts
        [
            '[
                dup block-has-clobber-spill?
                [ _ eliminate-block-clobber-spills ] [ drop ] if
            ] each-basic-block
        ]
        [
            values [ 0 > ] any? [ drop ] [
                stack-frame>> [
                    0 >>spill-area-size
                    cell >>spill-area-align drop
                ] when*
            ] if
        ]
        2bi
    ] [ drop ] if ;

: finalize-cfg ( cfg -- )
    {
        select-representations
        insert-gc-checks
        eliminate-write-barriers
        clear-uninitialized
        insert-save-contexts
        allocate-registers
        eliminate-clobber-spills
        build-stack-frame
    } apply-passes ;
