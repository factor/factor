USING: accessors alien alien.c-types arrays compiler.cfg.debugger
compiler.cfg.finalization compiler.cfg.instructions
compiler.cfg.linearization compiler.cfg.utilities cpu.architecture
kernel layouts locals math sequences system tools.test ;
QUALIFIED-WITH: alien.c-types c
IN: compiler.cfg.finalization.tests

cpu arm.64? [
    ! Empty assembly returns its first argument in X0.
    : seven-args ( -- n )
        1 2 3 4 5 6 7 c:ulonglong
        { c:ulonglong c:ulonglong c:ulonglong c:ulonglong
          c:ulonglong c:ulonglong c:ulonglong }
        cdecl [ ] alien-assembly ;

    : echo-ulong ( n -- n )
        c:ulonglong { c:ulonglong } cdecl [ ] alien-assembly ;

    : echo-long ( n -- n )
        c:longlong { c:longlong } cdecl [ ] alien-assembly ;

    ! Keep a tagged value live across the call and the allocating box.
    : live-across-call ( x -- n )
        dup -1 2 3 4 5 6 7 c:ulonglong
        { c:ulonglong c:ulonglong c:ulonglong c:ulonglong
          c:ulonglong c:ulonglong c:ulonglong }
        cdecl [ ] alien-assembly + + ;

    ! Shared spill slot in an int loop: preserve 32-bit sign extension
    ! while removing dead accumulator spills/reloads around the call.
    : echo-int ( n -- n )
        c:int { c:int } cdecl [ ] alien-assembly ;

    : int-call-loop ( init count -- n )
        [ drop echo-int ] each-integer ;

    ! Argument register cycle: swap two inputs across alien-assembly.
    : swap-and-first ( a b -- c )
        swap c:ulonglong { c:ulonglong c:ulonglong } cdecl [ ] alien-assembly ;

    ! Loop-carried double accumulator across an alien call and exit boxing.
    : echo-double ( x -- y )
        c:double { c:double } cdecl [ ] alien-assembly ;

    : double-call-loop ( init count -- x )
        [ drop echo-double ] each-integer ;

    ! Callback invoked indirectly through a C function pointer.
    : make-add-cb ( -- alien )
        c:int { c:int c:int } cdecl [ + ] alien-callback ;

    : call-add-cb ( a b fn -- c )
        c:int { c:int c:int } cdecl alien-indirect ;

    : spill-size ( word -- bytes )
        test-regs first stack-frame>> spill-area-size>> ;

    { 1 } [ seven-args ] unit-test
    { 0 } [ \ seven-args spill-size ] unit-test

    { 8 } [ \ live-across-call spill-size ] unit-test
    { 0x10000000000000001 } [ 1 live-across-call ] unit-test

    ! Sign extension of int return values is preserved across call-output forwarding.
    { -1 } [ 0xffffffff 10 int-call-loop ] unit-test
    { -2 } [ -2 5 int-call-loop ] unit-test
    { 0 } [
        \ int-call-loop test-regs first cfg>insns
        [ dup ##alien-assembly? [ reg-outputs>> first first spill-slot? ] [ drop f ] if ] count
    ] unit-test

    ! Double loop keeps accumulator in V0 across the call and sinks GC spill out of the loop.
    { 3.25 } [ 3.25 10 double-call-loop ] unit-test
    { 0 } [
        \ double-call-loop test-regs first cfg>insns
        [ dup ##alien-assembly? [
            [ reg-inputs>> first first spill-slot? ]
            [ reg-outputs>> first first spill-slot? ] bi or
        ] [ drop f ] if ] count
    ] unit-test

    ! Argument register cycles and callbacks remain correct.
    { 22 } [ 11 22 swap-and-first ] unit-test
    { 42 } [ 19 23 make-add-cb call-add-cb ] unit-test

    ! The box can read the register, but a later GC root still needs
    ! the tagged store and its space in the frame.
    { 1 t 8 } [ [let
        {
            T{ ##spill f 1 int-rep T{ spill-slot f 0 } }
            T{ ##branch }
        } insns>cfg :> cfg
        cfg stack-frame>> 8 >>spill-area-size drop
        T{ ##box f 2 T{ spill-slot f 0 } "from_signed_8" int-rep f }
        clone :> box
        T{ ##save-context } box
        T{ ##spill f 2 tagged-rep T{ spill-slot f 0 } }
        T{ ##safepoint f T{ gc-map f { T{ spill-slot f 0 } } H{ } } }
        4array 1 insns>block :> slow
        slow cfg entry>> successors>> push
        cfg eliminate-clobber-spills
        box src>>
        slow instructions>> [ ##spill? ] any?
        cfg stack-frame>> spill-area-size>>
    ] ] unit-test

    ! Immediate post-call reload is forwarded even when the output slot has
    ! a later read after a clobber, while retaining the call's output store.
    { t t t } [ [let
        T{ ##alien-assembly
            { reg-inputs V{ } }
            { stack-inputs V{ } }
            { reg-outputs { { T{ spill-slot f 0 } int-rep 0 } } }
            { dead-outputs { } }
            { cleanup 0 }
            { stack-size 0 }
            { quot [ ] }
        } clone :> call1
        T{ ##reload f 0 int-rep T{ spill-slot f 0 } } clone :> r1
        T{ ##alien-assembly
            { reg-inputs V{ } }
            { stack-inputs V{ } }
            { reg-outputs { } }
            { dead-outputs { } }
            { cleanup 0 }
            { stack-size 0 }
            { quot [ ] }
        } clone :> call2
        T{ ##reload f 1 int-rep T{ spill-slot f 0 } } clone :> r2
        { call1 r1 call2 r2 T{ ##return } } insns>cfg :> cfg
        cfg stack-frame>> 8 >>spill-area-size drop
        cfg eliminate-clobber-spills
        cfg entry>> instructions>> :> insns
        ! First reload eliminated, second reload retained, call1 store retained.
        insns [ ##reload? ] count 1 =
        call1 reg-outputs>> first first spill-slot?
        cfg stack-frame>> spill-area-size>> 8 =
    ] ] unit-test

    ! Derived roots keep both base and derived spill slots alive across a call.
    { t 16 } [ [let
        T{ ##spill f 1 tagged-rep T{ spill-slot f 0 } } clone :> base-spill
        T{ ##spill f 2 int-rep T{ spill-slot f 8 } } clone :> derived-spill
        T{ ##alien-invoke
            { reg-inputs V{ } }
            { stack-inputs V{ } }
            { reg-outputs { } }
            { dead-outputs { } }
            { cleanup 0 }
            { stack-size 0 }
            { gc-map T{ gc-map f { T{ spill-slot f 0 } } H{ { T{ spill-slot f 8 } T{ spill-slot f 0 } } } } }
        } clone :> call-insn
        { base-spill derived-spill call-insn T{ ##return } } insns>cfg :> cfg
        cfg stack-frame>> 16 >>spill-area-size drop
        cfg eliminate-clobber-spills
        cfg entry>> instructions>> [ ##spill? ] count 2 =
        cfg stack-frame>> spill-area-size>>
    ] ] unit-test

    { t } [
        { 0 0x7ffffffffffffff 0x800000000000000 0xffffffffffffffff }
        [ dup echo-ulong = ] all?
    ] unit-test

    { t } [
        { -0x8000000000000000 -0x800000000000001 -0x800000000000000
          0 0x7ffffffffffffff 0x800000000000000 0x7fffffffffffffff }
        [ dup echo-long = ] all?
    ] unit-test
] when
