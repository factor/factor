USING: accessors alien arrays compiler.cfg.debugger compiler.cfg.finalization
compiler.cfg.instructions compiler.cfg.utilities cpu.architecture
kernel locals math sequences system tools.test ;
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

    : spill-size ( word -- bytes )
        test-regs first stack-frame>> spill-area-size>> ;

    { 1 } [ seven-args ] unit-test
    { 0 } [ \ seven-args spill-size ] unit-test

    { 8 } [ \ live-across-call spill-size ] unit-test
    { 0x10000000000000001 } [ 1 live-across-call ] unit-test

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
