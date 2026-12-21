USING: alien alien.c-types arrays assocs compiler.cfg.comparisons
compiler.cfg.registers compiler.codegen.labels compiler.codegen.relocation
cpu.architecture cpu.x86.64 cpu.x86.assembler cpu.x86.assembler.operands make
namespaces sequences tools.test ;
IN: cpu.x86.64.tests

: assembly-test-1 ( -- x ) int { } cdecl [ RAX 3 MOV ] alien-assembly ;

{ 3 } [ assembly-test-1 ] unit-test

: assembly-test-2 ( a b -- x )
    int { int int } cdecl [
        param-reg-0 param-reg-1 ADD
        int-regs return-regs at first param-reg-0 MOV
    ] alien-assembly ;

{ 23 } [ 17 6 assembly-test-2 ] unit-test

{ B{ 73 131 198 24 } } [
    [ T{ ds-loc { n 3 } } %inc ] B{ } make
] unit-test

! High-half extraction must initialize a distinct destination. UNPCKHPD
! reads its first operand as well as its second; coalescing can hide this.
{ B{ 0x0f 0x28 0xc1 0x66 0x0f 0x15 0xc1 } } [
    [ XMM0 XMM1 float-4-rep %tail>head-vector ] B{ } make
] unit-test

{ B{ 0x0f 0x28 0xc1 0x66 0x0f 0x15 0xc1 } } [
    [ XMM0 XMM1 double-2-rep %tail>head-vector ] B{ } make
] unit-test

{ B{ 0x66 0x0f 0x15 0xc0 } } [
    [ XMM0 XMM0 float-4-rep %tail>head-vector ] B{ } make
] unit-test

! Narrow memory loads and integer conversions emit single MOVSX*/MOVZX*/MOV insns
{
    B{ 0x48 0x0f 0xbe 0x07 }
    B{ 0x0f 0xb6 0x07 }
    B{ 0x48 0x0f 0xbf 0x07 }
    B{ 0x0f 0xb7 0x07 }
    B{ 0x48 0x63 0x07 }
    B{ 0x8b 0x07 }
} [
    [ RAX RDI 0 f char %load-memory-imm ] B{ } make
    [ RAX RDI 0 f uchar %load-memory-imm ] B{ } make
    [ RAX RDI 0 f short %load-memory-imm ] B{ } make
    [ RAX RDI 0 f ushort %load-memory-imm ] B{ } make
    [ RAX RDI 0 f int %load-memory-imm ] B{ } make
    [ RAX RDI 0 f uint %load-memory-imm ] B{ } make
] unit-test

{
    B{ 0x48 0x0f 0xbe 0xc6 }
    B{ 0x40 0x0f 0xb6 0xc6 }
    B{ 0x48 0x0f 0xbf 0xc6 }
    B{ 0x0f 0xb7 0xc6 }
    B{ 0x48 0x63 0xc6 }
    B{ 0x89 0xf0 }
} [
    [ RAX RSI char %convert-integer ] B{ } make
    [ RAX RSI uchar %convert-integer ] B{ } make
    [ RAX RSI short %convert-integer ] B{ } make
    [ RAX RSI ushort %convert-integer ] B{ } make
    [ RAX RSI int %convert-integer ] B{ } make
    [ RAX RSI uint %convert-integer ] B{ } make
] unit-test

! Direct [R13+off] nursery allocation & check, and REX.W-free %mark-card
{ 23 18 8 } [
    [ RAX 32 array RCX %allot ] B{ } make length
    init-relocation [
        V{ } clone label-table set
        <label> dup 64 cc<= RAX RCX %check-nursery-branch resolve-label
    ] B{ } make length
    [ RAX RCX %mark-card ] B{ } make length
] unit-test

! +0.0 loads via XORPS (3 bytes, no literal pool); -0.0 preserves sign bit
{ B{ 0x0f 0x57 0xc0 } B{ 0x0f 0x57 0xc0 } t } [
    [ XMM0 0.0 %load-float ] B{ } make
    [ XMM0 0.0 %load-double ] B{ } make
    init-relocation [ XMM0 -0.0 %load-double ] B{ } make length 3 >
] unit-test

! Read-based safepoint (TEST [RIP+sp], ESP), [R13+688] t load, %abs-float, %float-sign-bit
{
    B{ 0x85 0x25 0x00 0x00 0x00 0x00 }
    B{ 0x49 0x8b 0x85 0xb0 0x02 0x00 0x00 }
    8
    B{ 0x66 0x0f 0x50 0xc1 0x83 0xe0 0x01 }
} [
    init-relocation [ %safepoint ] B{ } make
    [ RAX t %load-reference ] B{ } make
    init-relocation [ V{ } clone label-table set V{ } clone binary-literal-table set XMM0 XMM0 %abs-float ] B{ } make length
    [ RAX XMM1 %float-sign-bit ] B{ } make
] unit-test
