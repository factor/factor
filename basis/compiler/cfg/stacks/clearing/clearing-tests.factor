USING: accessors arrays compiler.cfg.instructions compiler.cfg.linearization
compiler.cfg.registers compiler.cfg.stacks.clearing compiler.cfg.utilities
kernel locals sequences tools.test vectors ;
IN: compiler.cfg.stacks.clearing.tests

! Profiling may collect at a loop poll before pending stack slots are written.
{
    V{
        T{ ##inc { loc D: 2 } { insn# 0 } }
        T{ ##clear { loc T{ ds-loc { n 1 } } } }
        T{ ##clear { loc T{ ds-loc } } }
        T{ ##safepoint { gc-map T{ gc-map } } { insn# 1 } }
    }
} [
    {
        T{ ##inc f D: 2 }
        T{ ##safepoint { gc-map T{ gc-map } } }
    } insns>cfg dup clear-uninitialized cfg>insns
] unit-test

! clear-uninitialized
{
    V{
        T{ ##inc { loc D: 2 } { insn# 0 } }
        T{ ##clear { loc T{ ds-loc { n 1 } } } }
        T{ ##clear { loc T{ ds-loc } } }
        T{ ##peek { loc D: 2 } { insn# 1 } }
    }
} [
    { T{ ##inc f D: 2 } T{ ##peek f f D: 2 } } insns>cfg
    dup clear-uninitialized cfg>insns
] unit-test

! dangerous-insn?
{
    t f t t
} [
    { { 0 { } } { 0 { } } } T{ ##peek { loc D: 0 } } dangerous-insn?
    { { 1 { } } { 0 { } } } T{ ##peek { loc D: 0 } } dangerous-insn?
    { { 2 { 0 1 } } { 0 { } } } T{ ##peek { loc D: 2 } } dangerous-insn?
    { { 0 { } } { 3 { } } } T{ ##call-gc } dangerous-insn?
] unit-test

! state>clears
{
    { }
} [
    { { 2 { } } { 0 { } } } state>clears
] unit-test

{
    {
        T{ ##clear { loc T{ ds-loc { n 1 } } } }
        T{ ##clear { loc T{ ds-loc } } }
    }
} [
    { { 2 { 0 1 } } { 0 { } } } state>clears
] unit-test

{ { } } [
    { { 0 { } } { 0 { } } } state>clears
] unit-test

{
    {
        T{ ##clear { loc T{ ds-loc } } }
        T{ ##clear { loc T{ rs-loc } } }
    }
} [
    { { 1 { 0 } } { 1 { 0 } } } state>clears
] unit-test

! Vacant slots created before a loop are cleared once at the loop pre-header,
! not repeatedly before ##safepoint inside the loop body.
{ 2 0 } [
    [let
        V{
            T{ ##inc { loc D: 2 } }
            T{ ##branch }
        } 0 insns>block :> b0
        V{
            T{ ##safepoint { gc-map T{ gc-map } } }
            T{ ##branch }
        } 1 insns>block :> b1
        V{
            T{ ##epilogue }
            T{ ##return }
        } 2 insns>block :> b2
        b1 1vector b0 successors<<
        b1 b2 2array >vector b1 successors<<
        b0 block>cfg dup clear-uninitialized
        drop
        b0 instructions>> [ ##clear? ] count
        b1 instructions>> [ ##clear? ] count
    ]
] unit-test
