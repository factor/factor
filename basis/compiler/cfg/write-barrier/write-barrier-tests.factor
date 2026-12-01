USING: accessors arrays compiler.cfg compiler.cfg.instructions
compiler.cfg.utilities compiler.cfg.write-barrier hashtables kernel
layouts locals namespaces sequences tools.test vectors ;
IN: compiler.cfg.write-barrier.tests

! Do need a write barrier on a random store.
{
    V{
        T{ ##peek f 1 }
        T{ ##set-slot f 2 1 3 }
        T{ ##write-barrier f 1 3 }
    }
} [
    V{
        T{ ##peek f 1 }
        T{ ##set-slot f 2 1 3 }
        T{ ##write-barrier f 1 3 }
    } write-barriers-step
] unit-test

{
    V{
        T{ ##peek f 1 }
        T{ ##set-slot-imm f 2 1 }
        T{ ##write-barrier-imm f 1 }
    }
} [
    V{
        T{ ##peek f 1 }
        T{ ##set-slot-imm f 2 1 }
        T{ ##write-barrier-imm f 1 }
    } write-barriers-step
] unit-test

! Don't need a write barrier on freshly allocated objects.
{
    V{
        T{ ##allot f 1 }
        T{ ##set-slot f 2 1 3 }
    }
} [
    V{
        T{ ##allot f 1 }
        T{ ##set-slot f 2 1 3 }
        T{ ##write-barrier f 1 3 }
    } write-barriers-step
] unit-test

{
    V{
        T{ ##allot f 1 }
        T{ ##set-slot-imm f 2 1 }
    }
} [
    V{
        T{ ##allot f 1 }
        T{ ##set-slot-imm f 2 1 }
        T{ ##write-barrier-imm f 1 }
    } write-barriers-step
] unit-test

! Do need a write barrier if there's a subroutine call between
! the allocation and the store.
{
    V{
        T{ ##allot f 1 }
        T{ ##box }
        T{ ##set-slot f 2 1 3 }
        T{ ##write-barrier f 1 3 }
    }
} [
    V{
        T{ ##allot f 1 }
        T{ ##box }
        T{ ##set-slot f 2 1 3 }
        T{ ##write-barrier f 1 3 }
    } write-barriers-step
] unit-test

{
    V{
        T{ ##allot f 1 }
        T{ ##box }
        T{ ##set-slot-imm f 2 1 }
        T{ ##write-barrier-imm f 1 }
    }
} [
    V{
        T{ ##allot f 1 }
        T{ ##box }
        T{ ##set-slot-imm f 2 1 }
        T{ ##write-barrier-imm f 1 }
    } write-barriers-step
] unit-test

! ##copy instructions
{
    V{
        T{ ##copy f 2 1 }
        T{ ##set-slot-imm f 3 1 }
        T{ ##write-barrier-imm f 2 }
    }
} [
    V{
        T{ ##copy f 2 1 }
        T{ ##set-slot-imm f 3 1 }
        T{ ##write-barrier-imm f 2 }
    } write-barriers-step
] unit-test

{
    V{
        T{ ##copy f 2 1 }
        T{ ##set-slot-imm f 3 2 }
        T{ ##write-barrier-imm f 1 }
    }
} [
    V{
        T{ ##copy f 2 1 }
        T{ ##set-slot-imm f 3 2 }
        T{ ##write-barrier-imm f 1 }
    } write-barriers-step
] unit-test

{
    V{
        T{ ##copy f 2 1 }
        T{ ##copy f 3 2 }
        T{ ##set-slot-imm f 3 1 }
        T{ ##write-barrier-imm f 2 }
    }
} [
    V{
        T{ ##copy f 2 1 }
        T{ ##copy f 3 2 }
        T{ ##set-slot-imm f 3 1 }
        T{ ##write-barrier-imm f 2 }
    } write-barriers-step
] unit-test

{
    V{
        T{ ##copy f 2 1 }
        T{ ##copy f 3 2 }
        T{ ##set-slot-imm f 4 1 }
        T{ ##write-barrier-imm f 3 }
    }
} [
    V{
        T{ ##copy f 2 1 }
        T{ ##copy f 3 2 }
        T{ ##set-slot-imm f 4 1 }
        T{ ##write-barrier-imm f 3 }
    } write-barriers-step
] unit-test

! Deduplicate write barriers within the same 16-byte granule (slots 2 and 3 on 64-bit)
{
    V{
        T{ ##peek f 1 }
        T{ ##set-slot-imm f 2 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
        T{ ##set-slot-imm f 3 1 3 7 }
    }
} [
    V{
        T{ ##peek f 1 }
        T{ ##set-slot-imm f 2 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
        T{ ##set-slot-imm f 3 1 3 7 }
        T{ ##write-barrier-imm f 1 3 7 }
    } write-barriers-step
] unit-test

! Do NOT deduplicate write barriers that may cross a 16-byte / card boundary (slots 1 and 2 on 64-bit)
{
    V{
        T{ ##peek f 1 }
        T{ ##set-slot-imm f 2 1 1 7 }
        T{ ##write-barrier-imm f 1 1 7 }
        T{ ##set-slot-imm f 3 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
    }
} [
    64-bit? [
        V{
            T{ ##peek f 1 }
            T{ ##set-slot-imm f 2 1 1 7 }
            T{ ##write-barrier-imm f 1 1 7 }
            T{ ##set-slot-imm f 3 1 2 7 }
            T{ ##write-barrier-imm f 1 2 7 }
        } write-barriers-step
    ] [
        V{
            T{ ##peek f 1 }
            T{ ##set-slot-imm f 2 1 1 7 }
            T{ ##write-barrier-imm f 1 1 7 }
            T{ ##set-slot-imm f 3 1 2 7 }
            T{ ##write-barrier-imm f 1 2 7 }
        }
    ] if
] unit-test

! Do NOT deduplicate across a gc-map-insn
{
    V{
        T{ ##peek f 1 }
        T{ ##set-slot-imm f 2 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
        T{ ##box }
        T{ ##set-slot-imm f 3 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
    }
} [
    V{
        T{ ##peek f 1 }
        T{ ##set-slot-imm f 2 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
        T{ ##box }
        T{ ##set-slot-imm f 3 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
    } write-barriers-step
] unit-test

! Propagate fresh allocations across non-GC diamond branches
{
    V{
        T{ ##set-slot-imm f 2 1 2 7 }
        T{ ##return }
    }
} [
    V{ T{ ##allot f 1 } T{ ##branch } } clone 0 insns>block
    V{ T{ ##branch } } clone 1 insns>block
    V{ T{ ##branch } } clone 2 insns>block
    V{ T{ ##set-slot-imm f 2 1 2 7 } T{ ##write-barrier-imm f 1 2 7 } T{ ##return } } clone 3 insns>block
    [| b0 b1 b2 b3 |
        b1 b2 2array >vector b0 successors<<
        b3 1array >vector b1 successors<<
        b3 1array >vector b2 successors<<
        b0 block>cfg eliminate-write-barriers
        b3 instructions>>
    ] call
] unit-test

! Do NOT eliminate write barrier if one branch contains a GC
{
    V{
        T{ ##set-slot-imm f 2 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
        T{ ##return }
    }
} [
    V{ T{ ##allot f 1 } T{ ##branch } } clone 0 insns>block
    V{ T{ ##call-gc } T{ ##branch } } clone 1 insns>block
    V{ T{ ##branch } } clone 2 insns>block
    V{ T{ ##set-slot-imm f 2 1 2 7 } T{ ##write-barrier-imm f 1 2 7 } T{ ##return } } clone 3 insns>block
    [| b0 b1 b2 b3 |
        b1 b2 2array >vector b0 successors<<
        b3 1array >vector b1 successors<<
        b3 1array >vector b2 successors<<
        b0 block>cfg eliminate-write-barriers
        b3 instructions>>
    ] call
] unit-test

! Do NOT eliminate write barrier if a branch is a kill-block (e.g. ##call)
{
    V{
        T{ ##set-slot-imm f 2 1 2 7 }
        T{ ##write-barrier-imm f 1 2 7 }
        T{ ##return }
    }
} [
    V{ T{ ##allot f 1 } T{ ##branch } } clone 0 insns>block
    V{ T{ ##call } T{ ##branch } } clone 1 insns>block t >>kill-block?
    V{ T{ ##branch } } clone 2 insns>block
    V{ T{ ##set-slot-imm f 2 1 2 7 } T{ ##write-barrier-imm f 1 2 7 } T{ ##return } } clone 3 insns>block
    [| b0 b1 b2 b3 |
        b1 b2 2array >vector b0 successors<<
        b3 1array >vector b1 successors<<
        b3 1array >vector b2 successors<<
        b0 block>cfg eliminate-write-barriers
        b3 instructions>>
    ] call
] unit-test

! Propagate freshness through ##phi when all branch inputs are fresh
{
    V{
        T{ ##set-slot-imm f 4 3 2 7 }
        T{ ##return }
    }
} [
    V{ T{ ##branch } } clone 0 insns>block
    V{ T{ ##allot f 1 } T{ ##branch } } clone 1 insns>block
    V{ T{ ##allot f 2 } T{ ##branch } } clone 2 insns>block
    [| b0 b1 b2 |
        b1 1 2array b2 2 2array 2array >hashtable :> phi-inputs
        T{ ##phi f 3 } clone phi-inputs >>inputs
        T{ ##set-slot-imm f 4 3 2 7 }
        T{ ##write-barrier-imm f 3 2 7 }
        T{ ##return } 4array >vector 3 insns>block :> b3
        b1 b2 2array >vector b0 successors<<
        b3 1array >vector b1 successors<<
        b3 1array >vector b2 successors<<
        b0 block>cfg eliminate-write-barriers
        b3 instructions>> rest
    ] call
] unit-test
