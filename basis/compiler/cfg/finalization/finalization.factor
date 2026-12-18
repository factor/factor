! Copyright (C) 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators compiler.cfg
compiler.cfg.build-stack-frame compiler.cfg.def-use
compiler.cfg.gc-checks compiler.cfg.instructions
compiler.cfg.predecessors compiler.cfg.register-allocation
compiler.cfg.representations compiler.cfg.rpo compiler.cfg.save-contexts
compiler.cfg.stacks.clearing compiler.cfg.utilities
compiler.cfg.write-barrier cpu.architecture kernel layouts
locals math math.order ranges sequences system vectors ;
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

! Instructions that never implicitly clobber allocatable registers outside
! defs-vregs / temp-vregs and never overwrite spill slots (other than ##spill).
UNION: spill-scan-safe-insn
    ##spill ##save-context ##peek ##replace ##inc ##copy ##reload
    ##sar-imm ##shl-imm ##shr-imm ##add-imm ##sub-imm ##and-imm ##or-imm ##xor-imm
    ##load-integer ##load-reference ##load-tagged ##convert-integer
    ##unbox-any-c-ptr ##unbox-alien
    ##tagged>integer ##integer>scalar ##scalar>integer
    ##single>double-float ##double>single-float
    ##load-memory-imm ##store-memory-imm ##local-allot ;

: save-context-clobbers? ( reg save-ctx -- ? )
    cpu arm.64? [ 2drop f ] [
        [ temp1>> = ] [ temp2>> = ] 2bi or
    ] if ;

: record-insn-clobbers ( insn clobbered -- )
    over ##save-context? cpu arm.64? and [ 2drop ] [
        [ [ defs-vregs ] [ temp-vregs ] bi ] dip
        [ '[ t swap _ set-at ] each ] curry bi@
    ] if ;

:: scan-call-spills ( out -- spill-map spill-indices )
    H{ } clone :> clobbered
    H{ } clone :> seen-slots
    H{ } clone :> spill-map
    H{ } clone :> spill-indices
    out length 1 - :> k!
    [ k 0 >= [ k out nth spill-scan-safe-insn? ] [ f ] if ] [
        k out nth :> cur
        cur ##spill? [
            cur dst>> n>> :> slot
            slot seen-slots key? [
                t slot seen-slots set-at
                cur src>> clobbered key? [
                    cur [ src>> ] [ rep>> ] bi 2array slot spill-map set-at
                    k slot spill-indices set-at
                ] unless
            ] unless
        ] [
            cur clobbered record-insn-clobbers
        ] if
        k 1 - k!
    ] while
    spill-map spill-indices ;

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

:: remove-dead-spills ( out spill-indices counts -- )
    H{ } clone :> dead-idx
    spill-indices [| slot idx |
        slot counts at 1 <= [
            t idx dead-idx set-at
            0 slot counts set-at
        ] when
    ] assoc-each
    dead-idx assoc-empty? [
        0 :> write!
        out length <iota> [| read |
            read dead-idx key? [
                read out nth write out set-nth
                write 1 + write!
            ] unless
        ] each
        write out set-length
    ] unless ;

:: forward-call-inputs ( insn out counts -- )
    cpu arm.64? :> allow-stack?
    cpu arm.64?
    cpu x86.64? insn stack-inputs>> empty? and or :> allow-multi?
    insn ##alien-invoke?
    insn ##alien-assembly? or
    insn ##alien-indirect? [ insn src>> spill-slot? ] [ f ] if or
    allow-multi? insn [ reg-inputs>> length 1 <= ] [ stack-inputs>> empty? ] bi and or and [
        out scan-call-spills :> ( spill-map spill-indices )
        spill-map assoc-empty? [
            insn [ spill-map counts forward-input-list ] change-reg-inputs drop
            allow-stack? [
                insn [ spill-map counts forward-input-list ] change-stack-inputs drop
            ] when
            out spill-indices counts remove-dead-spills
        ] unless
    ] when ;

:: forward-box/unbox-input ( insn out counts -- )
    out empty? not insn src>> spill-slot? and [
        out length 1 - :> idx!
        f :> save-ctx!
        idx out nth ##save-context? idx 0 > and [
            idx out nth save-ctx!
            idx 1 - idx!
        ] when
        idx out nth :> prev
        prev ##spill? [
            prev dst>> insn src>> =
            prev rep>> insn ##unbox? [ tagged-rep ] [ insn rep>> ] if = and
            save-ctx [ prev src>> swap save-context-clobbers? not ] [ t ] if* and [
                prev src>> insn src<<
                prev dst>> counts dec-spill-count 1 <= [
                    idx out remove-nth! drop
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
            { [ insn ##alien-invoke? insn ##alien-indirect? insn ##alien-assembly? or or ] [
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

! Linear scan may insert a spill on the edge to the integer boxing
! slow path. ARM64 ##clear uses a reserved temporary and neither
! ##branch nor ##save-context changes an allocatable register.
: edge-spill ( bb -- spill/f )
    predecessors>> dup length 1 = [
        first instructions>> dup length 2 = [
            first2 ##branch? over ##spill? and [ drop f ] unless
        ] [ drop f ] if
    ] [ drop f ] if ;

:: forward-edge-box ( bb counts candidates -- )
    bb instructions>> [ ##clear? ] trim-head-slice :> insns
    insns length 2 >= [
        insns first2 :> ( save box )
        save ##save-context? box ##box? and [
            bb edge-spill [| spill |
                spill dst>> box src>> =
                spill rep>> int-rep = and box rep>> int-rep = and [
                    spill src>> box src<<
                    spill dst>> counts dec-spill-count
                    spill dst>> n>> candidates set-at
                ] when
            ] when*
        ] when
    ] when ;

:: forward-return-reloads ( bb candidates -- )
    bb instructions>> [ alien-call-insn? ] any? [
        f :> prev!
        bb [
            [| insn |
                prev insn candidates forward-call-output
                insn prev!
            ] reject
        ] change-instructions drop
    ] when ;

! Count every remaining reference except plain stores. If only the
! call and its immediate reload remain, all stores to that slot are
! dead. Other uses (including GC maps) must keep the slot alive.
:: eliminate-boxed-return-spills ( cfg counts -- )
    H{ } clone :> candidates
    cfg needs-predecessors
    cfg [ counts candidates forward-edge-box ] each-basic-block
    candidates assoc-empty? [
        cfg [
            instructions>> [| insn |
                insn ##spill? [
                    insn dst>> n>> candidates key? [
                        insn dst>> candidates dec-spill-count drop
                    ] when
                ] when
            ] each
        ] each-basic-block
        cfg [ candidates forward-return-reloads ] each-basic-block
        cfg [
            [
                [| insn |
                    insn ##spill? [
                        insn dst>> n>> candidates at 0 =
                    ] [ f ] if
                ] reject
            ] change-instructions drop
        ] each-basic-block
        candidates [| slot n | n zero? [ 0 slot counts set-at ] when ] assoc-each
    ] unless ;

! Slot starts are allocation boundaries. Trim only a dead suffix so
! live offsets, alignment, and GC maps are unchanged.
:: trim-spill-area ( cfg counts -- )
    cfg stack-frame>> :> frame
    -1 :> last-live!
    counts [| offset n | n 0 > [ offset last-live max last-live! ] when ] assoc-each
    last-live -1 = [
        frame 0 >>spill-area-size cell >>spill-area-align drop
    ] [
        cpu arm.64? [
            frame spill-area-size>> :> size!
            counts [| offset n |
                offset last-live > [ offset size min size! ] when
            ] assoc-each
            size frame spill-area-size<<
        ] when
    ] if ;

PRIVATE>

: eliminate-clobber-spills ( cfg -- )
    dup cfg-has-clobber-spill? [
        dup cfg-spill-counts
        cpu arm.64? [
            over post-order [ instructions>> [ ##box? ] any? ] any?
            [ 2dup eliminate-boxed-return-spills ] when
        ] when
        [
            '[
                dup block-has-clobber-spill?
                [ _ eliminate-block-clobber-spills ] [ drop ] if
            ] each-basic-block
        ]
        [ trim-spill-area ]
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
