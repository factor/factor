! Copyright (C) 2026 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs compiler.cfg compiler.cfg.def-use compiler.cfg.instructions
compiler.cfg.linear-scan.allocation.state compiler.cfg.linear-scan.assignment
compiler.cfg.linear-scan.live-intervals compiler.cfg.linear-scan.ranges
compiler.cfg.linearization compiler.cfg.register-allocation.ssa
compiler.cfg.registers compiler.cfg.renaming.functor compiler.cfg.utilities
heaps kernel locals make math namespaces sequences sets ;
IN: compiler.cfg.register-allocation.ssa.phases

! This is a paired interface. Its endpoints must not be fed to the old
! all-operands-at-once assignment pass. Instruction numbers remain even.
! Calls retain the existing indivisible ABI/synchronization point.
: phase-split-insn? ( insn -- ? )
    dup clobber-insn? swap gc-check-insn? or not ;

:: ssa-input-phase ( insn index -- n )
    insn insn#>>
    insn phase-split-insn? [
        index zero? insn def-is-use-insn? not and [ ] [ 1 + ] if
    ] when ;

: ssa-output-phase ( insn -- n )
    dup insn#>> swap phase-split-insn? [ 1 + ] when ;

:: record-phase-temp ( vreg n -- )
    vreg vreg>live-interval :> interval
    n n 1 + interval ranges>> add-range
    n interval f (add-use) vreg rep-of >>def-rep drop ;

:: compute-phase-insn-intervals ( insn -- )
    insn phase-split-insn? [
        insn defs-vregs [ insn ssa-output-phase f record-def ] each
        insn uses-vregs length <iota> <reversed> [| index |
            index insn uses-vregs nth insn index ssa-input-phase f record-use
        ] each
        insn temp-vregs [ insn insn#>> record-phase-temp ] each
    ] [ insn compute-live-intervals* ] if ;

: phase-block-from ( bb -- n )
    block-from 1 + ;

:: compute-phase-ssa-block ( bb -- )
    bb phase-block-from from namespaces:set
    bb block-to 1 + to namespaces:set
    bb handle-live-out
    bb instructions>> <reversed> [
        dup ##phi? [
            dst>> from get over phi-entry-positions get set-at
            from get t record-def
        ] [ compute-phase-insn-intervals ] if
    ] each ;

:: compute-phase-ssa-intervals-with-locations ( cfg fixed-locations -- intervals/sync-points )
    H{ } clone live-intervals namespaces:set
    H{ } clone phi-entry-positions namespaces:set
    cfg linearization-order <reversed> [ compute-phase-ssa-block ] each
    live-intervals get values fixed-locations ssa-register-intervals
    dup [ finish-live-interval ] each
    cfg cfg>sync-points append ;

: compute-phase-ssa-intervals ( cfg -- intervals/sync-points )
    f compute-phase-ssa-intervals-with-locations ;

! A reload at late n+1 runs before the actual instruction. It may overwrite
! a dying early input even though their abstract ranges are disjoint. Final
! unsplit SSA coloring with source-level reload instructions needs no such
! transport. A splitting allocator must move input-bearing reloads to early
! n (and extend their ranges); output-only intervals may still start late.
ERROR: unsafe-late-ssa-reload interval ;

:: check-phase-ssa-transports ( cfg intervals -- )
    intervals [ reload-from>> ] any? [
        HS{ } clone :> late
        cfg cfg>insns [| insn |
            insn ##phi? not insn phase-split-insn? and [
                insn insn#>> 1 + late adjoin
            ] when
        ] each
        intervals [| interval |
            interval reload-from>> [
                interval live-interval-start late in?
                [ interval unsafe-late-ssa-reload ] when
            ] when
        ] each
    ] when ;

! Allocator parallel transitions execute after interval expiry/activation,
! before any instruction-generated GC saves. Phi pseudo-instructions also
! own transport points even though their machine instruction is omitted.
SYMBOL: phase-insn-prefixes
:: emit-phase-insn-prefix ( insn -- )
    phase-insn-prefixes get [| prefixes |
        insn insn#>> prefixes at [
            % insn insn#>> prefixes delete-at
        ] when*
    ] when* ;

SYMBOL: phase-input-registers

: phase-input>register ( vreg -- reg/slot )
    phase-input-registers get at ;

RENAMING: phase-assign [ vreg>reg ] [ phase-input>register ] [ vreg>reg ]

:: assign-phase-insn ( insn -- )
    insn insn#>> prepare-insn
    insn emit-phase-insn-prefix
    insn ##phi? [ ] [
        insn phase-split-insn? [
            H{ } clone :> inputs
            insn uses-vregs :> uses
            insn def-is-use-insn? uses empty? or [ ] [
                uses first dup vreg>reg swap inputs set-at
            ] if
            insn insn#>> 1 + prepare-insn
            uses [| value index |
                index zero? insn def-is-use-insn? not and [ ] [
                    value vreg>reg value inputs set-at
                ] if
            ] each-index
            inputs phase-input-registers namespaces:set
            insn [ phase-assign-insn-uses ]
                [ phase-assign-insn-defs ]
                [ phase-assign-insn-temps ] tri
        ] [ insn assign-all-registers ] if
        insn emit-insn
    ] if ;

! Entry transports execute in the successor. Edge maps describe their
! source homes, before the reload, so every predecessor initializes those
! homes. Phi results with an entry reload similarly receive their value in
! memory before the reload copies it into the allocated register.
:: record-phase-entry-locations ( bb reloads -- )
    reloads empty? [
        bb compute-ssa-live-in bb record-phi-locations
    ] [
        pending-interval-assoc get clone :> incoming
        reloads [| interval |
            interval reload-from>> interval vreg>> incoming set-at
        ] each
        incoming pending-interval-assoc [
            bb compute-ssa-live-in bb record-phi-locations
        ] with-variable
    ] if ;

! Optional identity-keyed recording lets an allocator decide entry transport
! after actual outgoing locations are known. It records only instructions
! emitted by activation, never instruction prefixes or GC saves. Passing the
! table explicitly avoids persistent observer state across compilations.
:: activate-recorded-entry ( interval records -- )
    interval records key? [
        [ interval activate-interval ] V{ } make
        dup interval records set-at %
    ] [ interval activate-interval ] if ;

:: assign-phase-ssa-block-recording ( bb records -- )
    bb expire-at-block-entry
    bb basic-block namespaces:set
    bb [ [
        bb phase-block-from :> entry
        entry unhandled-intervals get [ = ] with heap-pop-while :> entering
        entering [ reload-from>> ] filter :> reloads
        records [ entering [ records activate-recorded-entry ] each ]
        [ entering [ activate-interval ] each ] if
        bb reloads record-phase-entry-locations
        [ assign-phase-insn ] each
    ] V{ } make ] change-instructions
    compute-ssa-live-out ;

: assign-phase-ssa-block ( bb -- )
    f assign-phase-ssa-block-recording ;

:: assign-phase-ssa-registers-recording ( cfg intervals fixed-locations records -- )
    check-allocation? get [ cfg intervals check-phase-ssa-transports ] when
    intervals init-assignment
    fixed-locations seed-ssa-fixed-locations
    H{ } clone phi-locations namespaces:set
    cfg linearization-order [ kill-block?>> ] reject
    [ records assign-phase-ssa-block-recording ] each ;

: assign-phase-ssa-registers-with-locations ( cfg intervals fixed-locations -- )
    f assign-phase-ssa-registers-recording ;

: assign-phase-ssa-registers ( cfg intervals -- )
    f assign-phase-ssa-registers-with-locations ;
