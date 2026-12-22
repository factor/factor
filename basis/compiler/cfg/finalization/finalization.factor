! Copyright (C) 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators compiler.cfg
compiler.cfg.build-stack-frame compiler.cfg.def-use
compiler.cfg.gc-checks compiler.cfg.instructions
compiler.cfg.linear-scan.live-intervals compiler.cfg.predecessors
compiler.cfg.register-allocation compiler.cfg.representations
compiler.cfg.rpo compiler.cfg.save-contexts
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

: phys-reg? ( obj -- ? )
    dup [ spill-slot? not ] when ; inline

: offset-mask ( offset rep -- mask )
    rep-size 2^ 1 - swap shift ; inline

: slot-mask ( slot rep -- mask )
    [ n>> ] dip offset-mask ; inline

: gc-root-mask ( slot -- mask )
    n>> cell 2^ 1 - swap shift ; inline

: gc-map-live-mask ( gc-map/f -- mask )
    [
        0
        over gc-roots>> [ dup spill-slot? [ gc-root-mask bitor ] [ drop ] if ] each
        swap derived-roots>> [
            [ dup spill-slot? [ gc-root-mask bitor ] [ drop ] if ] bi@
        ] assoc-each
    ] [ 0 ] if* ;

: slot-list-mask ( items -- mask )
    0 [
        [ first ] [ second ] bi
        over spill-slot? [ slot-mask bitor ] [ 2drop ] if
    ] reduce ;

:: kill-slot-overlap ( slot rep avail -- )
    slot rep slot-mask :> mask
    avail keys [| k |
        k avail at second :> rrep
        k rrep offset-mask mask bitand zero? [ k avail delete-at ] unless
    ] each ;

:: kill-reg ( reg avail -- )
    avail keys [| k |
        k avail at first reg = [ k avail delete-at ] when
    ] each ;

:: intersect-avail ( avail1 avail2 -- avail' )
    H{ } clone :> out
    avail1 [| k v |
        k avail2 at v = [ v k out set-at ] when
    ] assoc-each
    out ;

:: transfer-avail-insn ( insn avail -- )
    {
        { [ insn ##spill? ] [
            insn dst>> spill-slot? [
                insn dst>> insn rep>> avail kill-slot-overlap
                insn src>> phys-reg? [
                    insn [ src>> ] [ rep>> ] bi 2array
                    insn dst>> n>> avail set-at
                ] when
            ] when
        ] }
        { [ insn ##reload? ] [
            insn dst>> phys-reg? [ insn dst>> avail kill-reg ] when
            insn dst>> phys-reg? insn src>> spill-slot? and [
                insn [ dst>> ] [ rep>> ] bi 2array
                insn src>> n>> avail set-at
            ] when
        ] }
        { [ insn ##safepoint? ] [
            safepoint-preserved-reg-classes :> preserved
            insn gc-map>> gc-map-live-mask :> gc-mask
            avail keys [| k |
                k avail at second :> rep
                rep tagged-rep?
                rep reg-class-of preserved member? not or
                k rep offset-mask gc-mask bitand zero? not or [
                    k avail delete-at
                ] when
            ] each
        ] }
        { [ insn alien-call-insn? ] [
            avail clear-assoc
            cpu x86.32? [
                insn reg-outputs>> dup [ first spill-slot? ] all? [
                    [| item |
                        item third phys-reg? [
                            item third item second 2array
                            item first n>> avail set-at
                        ] when
                    ] each
                ] [ drop ] if
            ] unless
        ] }
        { [ insn clobber-insn? insn ##call-gc? or insn ##call? or
            insn ##prologue? or insn ##epilogue? or insn ##callback-stack? or ] [
            avail clear-assoc
        ] }
        [
            insn ##save-context? cpu arm.64? and [
                insn defs-vregs [
                    dup phys-reg? [ avail kill-reg ] [
                        spill-slot? [ avail clear-assoc ] when
                    ] if
                ] each
                insn temp-vregs [
                    dup phys-reg? [ avail kill-reg ] [ drop ] if
                ] each
            ] unless
            insn gc-map-insn? [
                insn gc-map>> gc-map-live-mask :> gc-mask
                avail keys [| k |
                    k avail at second :> rep
                    rep tagged-rep?
                    k rep offset-mask gc-mask bitand zero? not or [
                        k avail delete-at
                    ] when
                ] each
            ] when
        ]
    } cond ;

:: compute-available-spills ( cfg -- avail-in )
    cfg needs-predecessors
    cfg post-order reverse :> rpo
    H{ } clone :> avail-in
    H{ } clone :> avail-out
    t :> changed!
    [ changed ] [
        f changed!
        rpo [| bb |
            bb predecessors>> :> preds
            preds empty? [
                H{ } clone
            ] [
                f :> acc!
                preds [| p |
                    p avail-out at [| pout |
                        acc [ pout intersect-avail ] [ pout clone ] if* acc!
                    ] when*
                ] each
                acc [ H{ } clone ] unless*
            ] if :> in-state
            in-state bb avail-in set-at
            in-state clone :> state
            bb instructions>> [ state transfer-avail-insn ] each
            bb avail-out at state = [
                state bb avail-out set-at
                t changed!
            ] unless
        ] each
    ] while
    avail-in ;

:: insn-spill-uses-mask ( insn -- mask )
    0 :> m!
    {
        { [ insn ##reload? ] [
            insn src>> spill-slot? [
                m insn src>> insn rep>> slot-mask bitor m!
            ] when
        ] }
        { [ insn ##box? ] [
            insn src>> spill-slot? [
                m insn src>> insn rep>> slot-mask bitor m!
            ] when
        ] }
        { [ insn ##unbox? ] [
            insn src>> spill-slot? [
                m insn src>> tagged-rep slot-mask bitor m!
            ] when
        ] }
        { [ insn ##box-long-long? ] [
            insn src1>> spill-slot? [ m insn src1>> int-rep slot-mask bitor m! ] when
            insn src2>> spill-slot? [ m insn src2>> int-rep slot-mask bitor m! ] when
        ] }
        { [ insn ##unbox-long-long? ] [
            insn src>> spill-slot? [ m insn src>> tagged-rep slot-mask bitor m! ] when
        ] }
        { [ insn alien-call-insn? ] [
            m insn reg-inputs>> slot-list-mask bitor m!
            m insn stack-inputs>> slot-list-mask bitor m!
            insn ##alien-indirect? [
                insn src>> spill-slot? [
                    m insn src>> int-rep slot-mask bitor m!
                ] when
            ] when
        ] }
        { [ insn ##callback-outputs? ] [
            m insn reg-inputs>> slot-list-mask bitor m!
        ] }
        [
            insn uses-vregs [
                dup spill-slot? [ char-16-rep slot-mask m swap bitor m! ] [ drop ] if
            ] each
            insn temp-vregs [
                dup spill-slot? [ char-16-rep slot-mask m swap bitor m! ] [ drop ] if
            ] each
        ]
    } cond
    insn gc-map-insn? [
        m insn gc-map>> gc-map-live-mask bitor m!
    ] when
    m ;

: insn-spill-defs-mask ( insn -- mask )
    {
        { [ dup ##spill? ] [ dup dst>> spill-slot? [ [ dst>> ] [ rep>> ] bi slot-mask ] [ drop 0 ] if ] }
        { [ dup alien-call-insn? ] [ reg-outputs>> slot-list-mask ] }
        { [ dup ##callback-inputs? ] [ [ reg-outputs>> slot-list-mask ] [ stack-outputs>> slot-list-mask ] bi bitor ] }
        [ drop 0 ]
    } cond ;

:: compute-spill-liveness ( cfg -- live-in live-out )
    cfg post-order :> po
    H{ } clone :> live-in
    H{ } clone :> live-out
    t :> changed!
    [ changed ] [
        f changed!
        po [| bb |
            0 bb successors>> [ live-in at 0 or bitor ] each :> out-mask
            out-mask bb live-out set-at
            out-mask :> live!
            bb instructions>> <reversed> [| insn |
                live insn insn-spill-defs-mask bitnot bitand
                insn insn-spill-uses-mask bitor live!
            ] each
            bb live-in at live = [
                live bb live-in set-at
                t changed!
            ] unless
        ] each
    ] while
    live-in live-out ;

: block-reloads-slot? ( bb slot rep -- ? )
    [ instructions>> ] 2dip '[
        dup ##reload? [
            [ src>> ] [ rep>> ] bi
            over spill-slot? [ [ n>> _ = ] [ _ = ] bi* and ] [ 2drop f ] if
        ] [ drop f ] if
    ] any? ;

! If a cold nursery-overflow ##call-gc block receives a non-tagged spill slot
! that is already available in a register on entry, sink the spill and restore
! into the cold GC block so the hot path before and after the check can keep
! the value in the register.
:: sink-call-gc-spills ( cfg avail-in -- pinned )
    cfg compute-spill-liveness nip :> live-out
    H{ } clone :> pinned
    cfg post-order [| bb |
        bb instructions>> :> insns
        insns length 2 =
        bb predecessors>> length 1 = and
        bb successors>> length 1 = and [
            insns first2 :> ( gc-insn br-insn )
            gc-insn ##call-gc? br-insn ##branch? and [
                bb predecessors>> first :> pred
                bb successors>> first :> succ
                succ pred successors>> member-eq? [
                    bb avail-in at :> avail
                    bb live-out at 0 or :> out-mask
                    gc-insn gc-map>> gc-map-live-mask :> gc-mask
                    V{ } clone :> saves
                    V{ } clone :> restores
                    H{ } clone :> used-regs
                    avail [| slot pair |
                        pair first2 :> ( reg rep )
                        slot rep offset-mask :> mask
                        rep tagged-rep? not
                        reg used-regs key? not and
                        mask gc-mask bitand zero? and
                        mask out-mask bitand zero? not and
                        succ slot rep block-reloads-slot? and [
                            t reg used-regs set-at
                            T{ ##spill f reg rep T{ spill-slot f slot } } clone
                            dup t swap pinned set-at saves push
                            T{ ##reload f reg rep T{ spill-slot f slot } } clone restores push
                        ] when
                    ] assoc-each
                    saves empty? [
                        V{ } clone :> new-insns
                        saves [ new-insns push ] each
                        gc-insn new-insns push
                        restores [ new-insns push ] each
                        br-insn new-insns push
                        new-insns bb instructions<<
                    ] unless
                ] when
            ] when
        ] when
    ] each
    pinned ;

:: forward-avail-input-list ( inputs avail -- inputs' )
    inputs [| item |
        item first :> loc
        loc spill-slot? [
            loc n>> avail at [| pair |
                pair second item second = [
                    item clone pair first 0 pick set-nth
                ] [ item ] if
            ] [ item ] if*
        ] [ item ] if
    ] map ;

:: forward-avail-call-inputs ( insn avail -- )
    cpu arm.64? :> allow-stack?
    cpu arm.64?
    cpu x86.64? insn stack-inputs>> empty? and or :> allow-multi?
    insn ##alien-invoke?
    insn ##alien-assembly? or
    insn ##alien-indirect? [ insn src>> spill-slot? ] [ f ] if or
    allow-multi? insn [ reg-inputs>> length 1 <= ] [ stack-inputs>> empty? ] bi and or and [
        insn [ avail forward-avail-input-list ] change-reg-inputs drop
        allow-stack? [
            insn [ avail forward-avail-input-list ] change-stack-inputs drop
        ] when
    ] when ;

:: apply-available-spills ( cfg avail-in pinned -- )
    cfg post-order [| bb |
        bb avail-in at clone :> avail
        bb instructions>> :> insns
        insns length V{ } new-resizable :> out
        insns [| insn |
            {
                { [ insn ##spill? ] [
                    insn pinned key? not
                    insn dst>> spill-slot? and insn src>> phys-reg? and
                    [
                        insn dst>> n>> avail at
                        insn [ src>> ] [ rep>> ] bi 2array =
                    ] [ f ] if [
                        ! Slot already holds this register with the same rep.
                    ] [
                        insn out push
                        insn avail transfer-avail-insn
                    ] if
                ] }
                { [ insn ##reload? ] [
                    insn src>> spill-slot? insn dst>> phys-reg? and [
                        insn src>> n>> avail at
                    ] [ f ] if dup [ second insn rep>> = ] [ f ] if* [
                        first :> avail-reg
                        avail-reg insn dst>> = [
                            ! Register already holds this slot value.
                        ] [
                            T{ ##copy f } clone
                                insn dst>> >>dst
                                avail-reg >>src
                                insn rep>> >>rep
                            out push
                            insn dst>> avail kill-reg
                            insn [ dst>> ] [ rep>> ] bi 2array
                            insn src>> n>> avail set-at
                        ] if
                    ] [
                        drop
                        insn out push
                        insn avail transfer-avail-insn
                    ] if
                ] }
                { [ insn alien-call-insn? ] [
                    insn avail forward-avail-call-inputs
                    insn out push
                    insn avail transfer-avail-insn
                ] }
                { [ insn ##box? insn ##unbox? or ] [
                    insn src>> spill-slot? [
                        insn src>> n>> avail at [| pair |
                            pair second insn ##unbox? [ tagged-rep ] [ insn rep>> ] if = [
                                pair first insn src<<
                            ] when
                        ] when*
                    ] when
                    insn out push
                    insn avail transfer-avail-insn
                ] }
                [
                    insn out push
                    insn avail transfer-avail-insn
                ]
            } cond
        ] each
        out bb instructions<<
    ] each ;

:: eliminate-dead-spills ( cfg -- )
    cfg compute-spill-liveness nip :> live-out
    cfg post-order [| bb |
        bb live-out at 0 or :> live!
        bb instructions>> :> insns
        insns length V{ } new-resizable :> rev-out
        insns <reversed> [| insn |
            {
                { [ insn ##spill? [ insn dst>> spill-slot? ] [ f ] if ] [
                    insn [ dst>> ] [ rep>> ] bi slot-mask :> mask
                    mask live bitand zero? [
                        ! Dead spill store.
                    ] [
                        insn rev-out push
                        live mask bitnot bitand live!
                    ] if
                ] }
                { [ insn alien-call-insn? ] [
                    cpu x86.32? not [
                        insn [
                            [| item |
                                item first spill-slot? [
                                    item [ first ] [ second ] bi slot-mask :> mask
                                    mask live bitand zero? item third phys-reg? and [
                                        item clone item third 0 pick set-nth
                                    ] [
                                        live mask bitnot bitand live!
                                        item
                                    ] if
                                ] [ item ] if
                            ] map
                        ] change-reg-outputs drop
                    ] [
                        live insn insn-spill-defs-mask bitnot bitand live!
                    ] if
                    live insn insn-spill-uses-mask bitor live!
                    insn rev-out push
                ] }
                [
                    live insn insn-spill-defs-mask bitnot bitand
                    insn insn-spill-uses-mask bitor live!
                    insn rev-out push
                ]
            } cond
        ] each
        rev-out reverse! bb instructions<<
    ] each ;

UNION: clobber-spill-insn ##alien-invoke ##alien-indirect ##alien-assembly ##box ##unbox ;

: block-has-clobber-spill? ( bb -- ? )
    instructions>> [ clobber-spill-insn? ] any? ;

: cfg-has-clobber-spill? ( cfg -- ? )
    cpu ppc? [ drop f ] [
        dup stack-frame>> [ spill-area-size>> 0 > ] [ f ] if*
        [ post-order [ block-has-clobber-spill? ] any? ] [ drop f ] if
    ] if ;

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

:: merge-spill-counts ( initial final -- counts )
    initial keys [ dup final at 0 or ] H{ } map>assoc ;

:: eliminate-clobber-spills ( cfg -- )
    cfg cfg-has-clobber-spill? [
        cfg cfg-spill-counts :> initial
        cfg compute-available-spills :> avail!
        cfg avail sink-call-gc-spills :> pinned
        pinned assoc-empty? [
            cfg compute-available-spills avail!
        ] unless
        cfg avail pinned apply-available-spills
        cfg eliminate-dead-spills
        cfg initial cfg cfg-spill-counts merge-spill-counts trim-spill-area
    ] when ;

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
