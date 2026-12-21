! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators
combinators.short-circuit compiler.cfg compiler.cfg.instructions
compiler.cfg.linear-scan.allocation.state
compiler.cfg.linear-scan.live-intervals
compiler.cfg.linearization compiler.cfg.liveness
compiler.cfg.register-allocation.rematerialization
compiler.cfg.registers compiler.cfg.renaming.functor
compiler.cfg.ssa.destruction.leaders compiler.cfg.utilities
cpu.architecture heaps kernel locals make math namespaces sequences ;
IN: compiler.cfg.linear-scan.assignment
QUALIFIED: sets

! This contains both active and inactive intervals; any interval
! such that start <= insn# <= end is in this set.
SYMBOL: pending-interval-heap
SYMBOL: pending-interval-assoc

! Locations choose their transport. Allocators can supply register homes
! without duplicating assignment or bypassing the shared move checker.
GENERIC: emit-save ( reg rep destination -- )
GENERIC: emit-restore ( reg rep source -- )

: insert-spill ( live-interval -- )
    [ reg>> ] [ spill-rep>> ] [ spill-to>> ] tri emit-save ;

: handle-spill ( live-interval -- )
    dup spill-to>> [ insert-spill ] [ drop ] if ;

: add-pending ( live-interval -- )
    [ dup live-interval-end pending-interval-heap get heap-push ]
    [ [ reg>> ] [ vreg>> ] bi pending-interval-assoc get set-at ]
    bi ;

: remove-pending ( live-interval -- )
    vreg>> pending-interval-assoc get delete-at ;

: vreg>spill-slot ( vreg -- spill-slot )
    dup rep-of lookup-spill-slot ;

: vreg>reg ( vreg -- reg/spill-slot )
    dup leader dup pending-interval-assoc get at
    [ 2nip ] [
        dup rematerialization-of
        [ 2nip ] [ swap rep-of lookup-spill-slot ] if*
    ] if* ;

: vregs>regs ( assoc -- assoc' )
    [ vreg>reg ] assoc-map ;

SYMBOL: unhandled-intervals

SYMBOL: machine-live-ins

: machine-live-in ( bb -- assoc )
    machine-live-ins get at ;

: compute-live-in ( bb -- )
    [ live-in vregs>regs ] keep machine-live-ins get set-at ;

SYMBOL: machine-edge-live-ins

: machine-edge-live-in ( predecessor bb -- assoc )
    machine-edge-live-ins get at at ;

: compute-edge-live-in ( bb -- )
    [ edge-live-ins get at [ vregs>regs ] assoc-map ] keep
    machine-edge-live-ins get set-at ;

SYMBOL: machine-live-outs

: machine-live-out ( bb -- assoc )
    machine-live-outs get at ;

: compute-live-out ( bb -- )
    [ live-out vregs>regs ] keep machine-live-outs get set-at ;

: expire-interval ( live-interval -- )
    [ remove-pending ] [ handle-spill ] bi ;

: expire-old-intervals ( n pending-heap -- )
    [ > ] with heap-pop-while [ expire-interval ] each ;

: insert-reload ( live-interval -- )
    [ reg>> ] [ reload-rep>> ] [ reload-from>> ] tri emit-restore ;

: handle-reload ( live-interval -- )
    dup reload-from>> [ insert-reload ] [ drop ] if ;

: activate-interval ( live-interval -- )
    [ add-pending ] [ handle-reload ] bi ;

: activate-new-intervals ( n unhandled-heap -- )
    [ = ] with heap-pop-while [ activate-interval ] each ;

: prepare-insn ( n -- )
    [ pending-interval-heap get expire-old-intervals ]
    [ unhandled-intervals get activate-new-intervals ] bi ;

RENAMING: assign [ vreg>reg ] [ vreg>reg ] [ vreg>reg ]

: assign-all-registers ( insn -- )
    [ assign-insn-defs ] [ assign-insn-uses ] [ assign-insn-temps ] tri ;

! A boundary-ending product must expire before another product of the
! same vreg activates. Its register was already captured in machine-live-out;
! resolve-data-flow emits any required store/copy on each actual CFG edge.
! Emitting its spill here would run in an unrelated layout successor, and
! moving it before a defining terminator would store the old register value.
: expire-at-block-entry ( bb -- )
    block-from pending-interval-heap get [ >= ] with heap-pop-while
    [ remove-pending ] each ;

: begin-block ( bb -- )
    {
        [ expire-at-block-entry ]
        [ basic-block namespaces:set ]
        [ block-from unhandled-intervals get activate-new-intervals ]
        [ compute-edge-live-in ]
        [ compute-live-in ]
    } cleave ;

: change-insn-gc-roots ( gc-map-insn quot: ( x -- x ) -- )
    [ gc-map>> ] dip [ [ gc-roots>> ] dip map! drop ]
    [ '[ [ _ bi@ ] assoc-map ] change-derived-roots drop ] 2bi ; inline

: gc-map-root-leaders ( gc-map -- leaders )
    [ gc-roots>> ] [ derived-roots>> keys ] bi append ;

: safepoint-clobbers-interval? ( live-interval -- ? )
    interval-reg-class safepoint-preserved-reg-classes member? not ;

:: spill-required? ( live-interval root-leaders n safepoint? -- ? )
    live-interval vreg>> root-leaders sets:in?
    [ t ] [
        n live-interval covers?
        [ safepoint? [ live-interval safepoint-clobbers-interval? ] [ t ] if ]
        [ f ] if
    ] if ;

: spill-intervals ( root-leaders n safepoint? -- live-intervals )
    [ pending-interval-heap get heap-members ] 3dip
    '[ _ _ _ spill-required? ] filter ;

! Region fragments retain their incoming type in reload-rep even when
! edge transport supplies the register without an explicit reload.
:: rep-at-insn ( n interval -- rep )
    n interval (find-use) :> use
    use [
        use n>> n > interval reload-rep>> and [
            interval reload-rep>>
        ] [ use { [ def-rep>> ] [ use-rep>> ] } 1|| ] if
    ] [ interval reload-rep>> ] if ;

: spill/reload ( n interval -- {reg,rep,slot} )
    [ rep-at-insn ] keep [ reg>> ] [ vreg>> ] bi
    dup rematerialization-of
    [ nip ] [ pick assign-spill-slot ] if* swapd 3array ;

M: object emit-save ##spill, ;

M: constant-recipe emit-save 3drop ;

M: object emit-restore ##reload, ;

M: constant-recipe emit-restore nip swap emit-rematerialization ;

: spill/reloads ( n intervals -- spill/reloads )
    [ spill/reload ] with map ;

:: spill/reloads-for-call-gc ( insn -- spill-seq )
    insn insn#>> :> n
    n
    insn gc-map>> gc-map-root-leaders
    n
    insn ##safepoint?
    spill-intervals
    spill/reloads ;

: emit-##call-gc ( insn -- )
    dup spill/reloads-for-call-gc
    dup [ first3 emit-save ] each
    swap ,
    [ first3 emit-restore ] each ;

: emit-gc-map-insn ( gc-map-insn -- )
    [ [ leader ] change-insn-gc-roots ]
    [ dup gc-check-insn? [ emit-##call-gc ] [ , ] if ]
    [ [ vreg>spill-slot ] change-insn-gc-roots ] tri ;

: emit-insn ( insn -- )
    dup gc-map-insn? [ emit-gc-map-insn ] [ , ] if ;

: assign-registers-in-block ( bb -- )
    dup begin-block
    [
        [
            [
                [ insn#>> prepare-insn ]
                [ assign-all-registers ]
                [ emit-insn ] tri
            ] each
        ] V{ } make
    ] change-instructions compute-live-out ;

: live-intervals>min-heap ( live-intervals -- min-heap )
    [ [ live-interval-start ] map ] keep zip >min-heap ;

: init-assignment ( live-intervals -- )
    live-intervals>min-heap unhandled-intervals namespaces:set
    <min-heap> pending-interval-heap namespaces:set
    H{ } clone pending-interval-assoc namespaces:set
    H{ } clone machine-live-ins namespaces:set
    H{ } clone machine-edge-live-ins namespaces:set
    H{ } clone machine-live-outs namespaces:set ;

: assign-registers ( cfg live-intervals -- )
    init-assignment
    linearization-order [ kill-block?>> ] reject
    [ assign-registers-in-block ] each ;
