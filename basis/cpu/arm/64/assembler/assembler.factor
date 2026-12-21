! Copyright (C) 2024 Giftpflanze.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.c-types arrays byte-vectors combinators
combinators.short-circuit compiler.codegen.labels
compiler.codegen.relocation compiler.constants cpu.architecture
cpu.arm.64.assembler.registers endian kernel locals make math
math.bitwise math.order namespaces sequences ;
FROM: math.bitwise => bits ;
FROM: alien.c-types => float ;
IN: cpu.arm.64.assembler

: insns ( n -- n ) 4 * ; inline


<PRIVATE
ERROR: register-width-error reg ;
: check-32-bit ( reg -- reg ) dup width>> 32 = [ register-width-error ] unless ;
: check-64-bit ( reg -- reg ) dup width>> 64 = [ register-width-error ] unless ;

ERROR: register-type-error reg ;
: check-zero-register  ( reg -- reg ) dup stack-register? [ register-type-error ] when ;
: check-stack-register ( reg -- reg ) dup  zero-register? [ register-type-error ] when ;

: check-general-register ( reg -- reg ) dup general-register? [ register-type-error ] unless ;
: check-vector-register  ( reg -- reg ) dup vector-register?  [ register-type-error ] unless ;
: check-fp-register      ( reg -- reg ) dup fp-register?      [ register-type-error ] unless ;

: R    ( Rn -- n )              check-general-register                      n>> ;
: R/ZR ( Rn -- n )              check-general-register check-zero-register  n>> ;
: W/ZR ( Wn -- n ) check-32-bit check-general-register check-zero-register  n>> ;
: X/ZR ( Xn -- n ) check-64-bit check-general-register check-zero-register  n>> ;
: R/SP ( Rn -- n )              check-general-register check-stack-register n>> ;
: X/SP ( Xn -- n ) check-64-bit check-general-register check-stack-register n>> ;
: F    ( Rn -- n )              check-fp-register                           n>> ;
: V    ( Vn -- n )              check-vector-register                       n>> ;
:  /ZR ( Rn -- n )                                     check-zero-register  n>> ;

! Load/store-pair uses the same register fields for general and FP/SIMD
! registers. General register 31 denotes ZR here, never SP.
: R/ZR/F ( Rn -- n ) dup general-register? [ R/ZR ] [ F ] if ;

: >zero-register ( reg -- new-reg )
    width>> {
        { 32 [ WZR ] }
        { 64 [ XZR ] }
        [ register-width-error ]
    } case ;
: insert-zero-register ( Rn operand -- ZR Rn operand ) [ [ >zero-register ] keep ] dip ;
: insert-zero-register* ( Rd operand -- Rd ZR operand ) [ dup >zero-register ] dip ;
PRIVATE>

: >W ( Xn -- Wn ) n>>  32 general-register boa ;
: >X ( Wn -- Xn ) n>>  64 general-register boa ;

: >B ( Vn -- Bn ) n>>   8 fp-register boa ;
: >H ( Vn -- Hn ) n>>  16 fp-register boa ;
: >S ( Vn -- Sn ) n>>  32 fp-register boa ;
: >D ( Vn -- Dn ) n>>  64 fp-register boa ;
: >Q ( Vn -- Qn ) n>> 128 fp-register boa ;

: >V ( Fn -- Vn ) n>> 128 vector-register boa ;


<PRIVATE
GENERIC: encode-type ( reg -- n )

M: general-register encode-type drop 0 ;
M:      fp-register encode-type drop 1 ;


GENERIC: encode-width ( reg -- sf/opc )

M: general-register encode-width
    width>> {
        { 32 [ 0 ] }
        { 64 [ 1 ] }
        [ register-width-error ]
    } case ;

M: fp-register encode-width
    width>> {
        { 32 [ 0 ] }
        { 64 [ 1 ] }
        { 128 [ 2 ] }
        [ register-width-error ]
    } case ;

ERROR: register-width-mismatch registers ;
: 1encode-width ( Rn -- Rn w ) dup encode-width ; inline

: 2encode-width ( Rn1 Rn2 -- Rn1 Rn2 w )
    2dup [ encode-width ] bi@ over =
    [ ] [ drop 2array register-width-mismatch ] if ; inline

:: 3encode-width ( Rn1 Rn2 Rn3 -- Rn1 Rn2 Rn3 w )
    Rn1 encode-width :> w
    Rn2 encode-width w = Rn3 encode-width w = and
    [ Rn1 Rn2 Rn3 w ]
    [ Rn1 Rn2 Rn3 3array register-width-mismatch ] if ; inline

:: 4encode-width ( Rn1 Rn2 Rn3 Rn4 -- Rn1 Rn2 Rn3 Rn4 w )
    Rn1 encode-width :> w
    Rn2 encode-width w = Rn3 encode-width w = and Rn4 encode-width w = and
    [ Rn1 Rn2 Rn3 Rn4 w ]
    [ Rn1 Rn2 Rn3 Rn4 4array register-width-mismatch ] if ; inline


GENERIC: encode-width* ( reg -- opc VR )

M: general-register encode-width*
    width>> {
        { 32 [ 0 0 ] }
        { 64 [ 2 0 ] }
        [ register-width-error ]
    } case ;

M: fp-register encode-width*
    width>> {
        {  32 [ 0 1 ] }
        {  64 [ 1 1 ] }
        { 128 [ 2 1 ] }
        [ register-width-error ]
    } case ;

ERROR: register-mismatch Rt Rt2 ;
: 2encode-width* ( Rt Rt2 -- Rt Rt2 opc VR )
    [ dup encode-width* ] bi@
    [ [ roll = ] bi@ and [ register-mismatch ] unless ] 2keep ;


GENERIC: encode-width** ( reg -- size VR opc1 shift )

M: general-register encode-width**
    width>> {
        { 32 [ 2 0 0 2 ] }
        { 64 [ 3 0 0 3 ] }
        [ register-width-error ]
    } case ;

M: fp-register encode-width**
    width>> {
        {   8 [ 0 1 0 0 ] }
        {  16 [ 1 1 0 1 ] }
        {  32 [ 2 1 0 2 ] }
        {  64 [ 3 1 0 3 ] }
        { 128 [ 0 1 1 4 ] }
        [ register-width-error ]
    } case ;


GENERIC: encode-width*** ( reg -- ftype )

M: fp-register encode-width***
    width>> {
        { 32 [ 0 ] }
        { 64 [ 1 ] }
        [ register-width-error ]
    } case ;

: 1encode-width*** ( R -- R ftype ) dup encode-width*** ; inline

: 2encode-width*** ( Rd Rn -- Rd Rn ftype )
    2dup [ encode-width*** ] bi@ over =
    [ ] [ drop 2array register-width-mismatch ] if ; inline

:: 3encode-width*** ( Rd Rn Rm -- Rd Rn Rm ftype )
    Rd encode-width*** :> ftype
    Rn encode-width*** ftype = Rm encode-width*** ftype = and
    [ Rd Rn Rm ftype ]
    [ Rd Rn Rm 3array register-width-mismatch ] if ; inline

:: 4encode-width*** ( Rd Rn Rm Ra -- Rd Rn Rm Ra ftype )
    Rd encode-width*** :> ftype
    Rn encode-width*** ftype = Rm encode-width*** ftype = and
    Ra encode-width*** ftype = and
    [ Rd Rn Rm Ra ftype ]
    [ Rd Rn Rm Ra 4array register-width-mismatch ] if ; inline


ERROR: immediate-width-error n bits ;
: check-unsigned-immediate ( n bits -- n )
    2dup bits pick = [ drop ] [ immediate-width-error ] if ;

: check-signed-immediate ( n bits -- n )
    2dup >signed pick = [ bits ] [ immediate-width-error ] if ;

ERROR: scaling-error n shift ;
: ?>> ( n shift -- n' )
    2dup bits [ neg shift ] [ scaling-error ] if-zero ;


TUPLE: operand register amount type ;

M: operand encode-width register>> encode-width ;

: >operand< ( operand -- register type amount )
    [ register>> ] [ type>> ] [ amount>> ] tri ;

TUPLE: extended-register < operand ;
C: <extended-register> extended-register

ERROR: immediate-error n ;
: check-amount ( uimm3 -- uimm3 )
    dup 0 4 between? [ immediate-error ] unless ;

: check-Wm ( Wm uimm3 -- Wm uimm3 )
    [ check-32-bit check-general-register check-zero-register ]
    [ check-amount ] bi* ;

: check-Xm ( Xm uimm3 -- Wm uimm3 )
    [ check-64-bit check-general-register check-zero-register ]
    [ check-amount ] bi* ;
PRIVATE>

: <UXTB> ( Rm uimm3 -- er ) check-Wm 0 <extended-register> ;
: <UXTH> ( Rm uimm3 -- er ) check-Wm 1 <extended-register> ;
: <UXTW> ( Rm uimm3 -- er ) check-Wm 2 <extended-register> ;
: <UXTX> ( Rm uimm3 -- er ) check-Xm 3 <extended-register> ;
: <SXTB> ( Rm uimm3 -- er ) check-Wm 4 <extended-register> ;
: <SXTH> ( Rm uimm3 -- er ) check-Wm 5 <extended-register> ;
: <SXTW> ( Rm uimm3 -- er ) check-Wm 6 <extended-register> ;
: <SXTX> ( Rm uimm3 -- er ) check-Xm 7 <extended-register> ;
: <LSL*> ( Rm uimm3 -- er ) check-amount over encode-width 2 + <extended-register> ;

<PRIVATE
TUPLE: shifted-register < operand ;
: <shifted-register> ( Rm amount type -- sr )
    [ over encode-width 5 + check-unsigned-immediate ] dip
    shifted-register boa ;
PRIVATE>

: <LSL> ( Rm uimm5/6 -- sr ) 0 <shifted-register> ;
: <LSR> ( Rm uimm5/6 -- sr ) 1 <shifted-register> ;
: <ASR> ( Rm uimm5/6 -- sr ) 2 <shifted-register> ;
: <ROR> ( Rm uimm5/6 -- sr ) 3 <shifted-register> ;


TUPLE: offset register offset type ;
<PRIVATE
C: <offset> offset
: >offset< ( index/offset -- register offset type ) [ register>> ] [ offset>> ] [ type>> ] tri ;
PRIVATE>

: [post] ( Xn imm -- offset ) 1 <offset> ;
: [pre]  ( Xn imm -- offset ) 3 <offset> ;

GENERIC: [+] ( Xn operand -- offset )
M: integer [+] 0 <offset> ;
M: extended-register [+] 2 <offset> ;
M: register [+] 0 <LSL*> [+] ;

: [] ( Xn -- address ) 0 [+] ;

<PRIVATE
PREDICATE: register-offset < offset type>> 2 = ;
PRIVATE>


TUPLE: vector-element register index size ;
C: <vector-element> vector-element
<PRIVATE
: >vector-element< ( element -- register index size )
    [ register>> ] [ index>> ] [ size>> ] tri ;
PRIVATE>

: B[] ( Vn i -- element ) 0 <vector-element> ;
: H[] ( Vn i -- element ) 1 <vector-element> ;
: S[] ( Vn i -- element ) 2 <vector-element> ;
: D[] ( Vn i -- element ) 3 <vector-element> ;


TUPLE: vector-shape size Q ;
C: <vector-shape> vector-shape
<PRIVATE
: sz>> ( shape -- sz ) size>> 1 bitand ;

ERROR: operand-error shape ;
: check-vector-shape ( shape -- shape )
    dup vector-shape? [ operand-error ] unless ;

: Q    ( shape -- Q )    check-vector-shape Q>>    ;
: size ( shape -- size ) check-vector-shape size>> ;
: sz   ( shape -- sz )   check-vector-shape sz>>   ;
PRIVATE>

CONSTANT:  8B T{ vector-shape f 0 0 }
CONSTANT: 16B T{ vector-shape f 0 1 }
CONSTANT:  4H T{ vector-shape f 1 0 }
CONSTANT:  8H T{ vector-shape f 1 1 }
CONSTANT:  2S T{ vector-shape f 2 0 }
CONSTANT:  4S T{ vector-shape f 2 1 }
CONSTANT:  1D T{ vector-shape f 3 0 }
CONSTANT:  2D T{ vector-shape f 3 1 }


CONSTANT: EQ  0 ! equal
                ! Z set
CONSTANT: NE  1 ! not equal
                ! Z clear
CONSTANT: HS  2 ! unsigned higher or same
CONSTANT: CS  2 ! C set
CONSTANT: LO  3 ! unsigned lower
CONSTANT: CC  3 ! C clear
CONSTANT: MI  4 ! negative (minus)
                ! N set
CONSTANT: PL  5 ! positive or zero (plus)
                ! N clear
CONSTANT: VS  6 ! overflow
                ! V set
CONSTANT: VC  7 ! no overflow
                ! V clear
CONSTANT: HI  8 ! unsigned higher
                ! C set and Z clear
CONSTANT: LS  9 ! unsigned lower or same
                ! C clear or Z set
CONSTANT: GE 10 ! greater or equal
                ! N equals V
CONSTANT: LT 11 ! less than
                ! N not equal to V
CONSTANT: GT 12 ! greater than
                ! Z clear and N equals V
CONSTANT: LE 13 ! less or equal
                ! Z set or N not equal to V
CONSTANT: AL 14 ! always
CONSTANT: NV 15 ! always (“never”)


GENERIC: ADD  ( Rd Rn operand -- )
GENERIC: ADDS ( Rd Rn operand -- )
GENERIC: SUB  ( Rd Rn operand -- )
GENERIC: SUBS ( Rd Rn operand -- )

GENERIC: NEG  ( Rd operand -- )
GENERIC: NEGS ( Rd operand -- )

M: shifted-register NEG  insert-zero-register* SUB  ;
M: shifted-register NEGS insert-zero-register* SUBS ;

M: register NEG  0 <LSL> NEG ;
M: register NEGS 0 <LSL> NEGS ;

<PRIVATE
: add/sub-register ( Rd Rn Rm -- Rd Rn operand )
    0 reach reach [ stack-register? ] either? [ <LSL*> ] [ <LSL> ] if ;
PRIVATE>

M: register ADD  add/sub-register ADD  ;
M: register ADDS add/sub-register ADDS ;
M: register SUB  add/sub-register SUB  ;
M: register SUBS add/sub-register SUBS ;

GENERIC: AND  ( Rn Rm operand -- )
GENERIC: BIC  ( Rn Rm operand -- )
GENERIC: ORR  ( Rn Rm operand -- )
GENERIC: ORN  ( Rn Rm operand -- )
GENERIC: EOR  ( Rn Rm operand -- )
GENERIC: EON  ( Rn Rm operand -- )
GENERIC: ANDS ( Rn Rm operand -- )
GENERIC: BICS ( Rn Rm operand -- )

: CMN ( Rn operand -- ) insert-zero-register ADDS ;
: CMP ( Rn operand -- ) insert-zero-register SUBS ;
: TST ( Rn operand -- ) insert-zero-register ANDS ;

GENERIC: LSL ( Rd Rn operand -- )
GENERIC: LSR ( Rd Rn operand -- )
GENERIC: ASR ( Rd Rn operand -- )
GENERIC: ROR ( Rd Rn operand -- )

GENERIC: STR ( Rt operand -- )
GENERIC: LDR ( Rt operand -- )

GENERIC: STRB ( Rt operand -- )
GENERIC: LDRB ( Rt operand -- )

GENERIC: STRH ( Rt operand -- )
GENERIC: LDRH ( Rt operand -- )

GENERIC: LDRSB ( Rt operand -- )
GENERIC: LDRSH ( Rt operand -- )
GENERIC: LDRSW ( Rt operand -- )

GENERIC#: STR* 1 ( Rt operand c-type -- )
GENERIC#: LDR* 1 ( Rt operand c-type -- )

GENERIC: MOV ( Rd operand -- )


<PRIVATE
: emit-insn ( u32 -- )
    building get dup byte-vector? [ push-uint ] [ drop 4 >le % ] if ;

MACRO: encode ( bitspec -- quot ) '[ _ bitfield* emit-insn ] ;


: split-ADR-immediate ( imm -- immlo immhi )
    [ 2 bits ] [ -2 shift 19 check-signed-immediate ] bi ;

: (ADR) ( Xd imm op -- )
    [ split-ADR-immediate ] dip {
        { 0b10000 24 }
        { X/ZR 0 }
        29
        5
        31
    } encode ;
PRIVATE>

: ADR  ( Xd imm -- )        0 (ADR) ;
: ADRP ( Xd imm -- ) 12 ?>> 1 (ADR) ;


: unsigned-immediate? ( n bits -- ? ) dupd bits = ;
<PRIVATE

PREDICATE: unshifted-add/sub-immediate < integer
    12 unsigned-immediate? ;

PREDICATE: shifted-add/sub-immediate < integer
    { [ 0 = not ] [ 12 bits zero? ] [ -12 shift 12 unsigned-immediate? ] } 1&& ;

GENERIC: split-add/sub-immediate ( imm -- sh uimm12 )
M: unshifted-add/sub-immediate split-add/sub-immediate 0 swap ;
M: shifted-add/sub-immediate split-add/sub-immediate -12 shift 1 swap ;

: add/sub-imm ( Rd Rn imm opc -- )
    [ 2encode-width ] 2dip [ split-add/sub-immediate ] dip {
        { 0b100010 23 }
        { R 0 }
        { R/SP 5 }
        31
        22
        10
        29
    } encode ;

PRIVATE>
UNION: add/sub-immediate unshifted-add/sub-immediate shifted-add/sub-immediate ;

M: add/sub-immediate ADD  [ check-stack-register ] 2dip 0 add/sub-imm ;
M: add/sub-immediate ADDS [ check-zero-register  ] 2dip 1 add/sub-imm ;
M: add/sub-immediate SUB  [ check-stack-register ] 2dip 2 add/sub-imm ;
M: add/sub-immediate SUBS [ check-zero-register  ] 2dip 3 add/sub-imm ;


<PRIVATE
:: repeating-element ( u esize -- u' esize' )
    esize 2 > [
        esize -1 shift :> half
        half on-bits :> mask
        u mask bitand :> lo
        u half neg shift lo = [
            lo half repeating-element
        ] [ u esize ] if
    ] [ u esize ] if ;

: trailing-zeros ( n -- tz )
    dup neg bitand log2 ; inline

:: decode-logical-immediate ( imm imm-width -- N imms immr ? )
    imm imm-width bits :> u
    u 0 = u imm-width on-bits = or [
        f f f f
    ] [
        u imm-width repeating-element :> ( elem esize )
        elem bit-count :> ones
        elem 1 bitand 0 = [
            elem trailing-zeros :> tz
            elem tz neg shift ones on-bits = [
                esize 64 = [ 1 ones 1 - ] [
                    0 esize 2 * neg 0x3f bitand ones 1 - bitor
                ] if
                esize tz - esize 1 - bitand t
            ] [ f f f f ] if
        ] [
            elem bitnot esize bits :> inv
            inv trailing-zeros :> tz
            esize ones - :> zeros
            inv tz neg shift zeros on-bits = [
                esize 64 = [ 1 ones 1 - ] [
                    0 esize 2 * neg 0x3f bitand ones 1 - bitor
                ] if
                ones tz - esize 1 - bitand t
            ] [ f f f f ] if
        ] if
    ] if ;

: (logical-immediate?) ( imm imm-width -- ? )
    decode-logical-immediate [ 3drop ] dip ;

PREDICATE: logical-32-bit-immediate < integer 32 (logical-immediate?) ;
PRIVATE>
PREDICATE: logical-64-bit-immediate < integer 64 (logical-immediate?) ;

<PRIVATE
UNION: logical-immediate
    logical-32-bit-immediate logical-64-bit-immediate ;

ERROR: logical-immediate-error imm imm-width ;
: Nimmrimms ( imm imm-width -- N imms immr )
    2dup decode-logical-immediate [
        [ 2drop ] 3dip
    ] [
        3drop logical-immediate-error
    ] if ;

: logical-imm ( Rd Rn imm opc -- )
    [ 2encode-width ] 2dip [ pick width>> Nimmrimms ] dip {
        { 0b100100 23 }
        { R 0 }
        { R/ZR 5 }
        31
        22
        10
        16
        29
    } encode ;
PRIVATE>

M: logical-immediate AND  [ check-stack-register ] 2dip 0 logical-imm ;
M: logical-immediate ORR  [ check-stack-register ] 2dip 1 logical-imm ;
M: logical-immediate EOR  [ check-stack-register ] 2dip 2 logical-imm ;
M: logical-immediate ANDS [ check-zero-register  ] 2dip 3 logical-imm ;

: MOVbi ( Rd imm -- ) insert-zero-register* ORR ;


<PRIVATE
:: move-wide-imm ( Rd uimm16 hw opc -- )
    uimm16 16 check-unsigned-immediate drop
    Rd uimm16 hw opc
    [ 1encode-width ] 3dip [ pick 1 + check-unsigned-immediate ] dip {
        { 0b100101 23 }
        { R/ZR 0 }
        31
        5
        21
        29
    } encode ;
PRIVATE>

: MOVN ( Rd uimm16 hw -- ) 0 move-wide-imm ;
: MOVZ ( Rd uimm16 hw -- ) 2 move-wide-imm ;
: MOVK ( Rd uimm16 hw -- ) 3 move-wide-imm ;

M: integer MOV 0 MOVZ ;


<PRIVATE
:: bitfield ( Rd Rn immr imms opc -- )
    Rn encode-width 5 + :> nbits
    Rd Rn immr nbits check-unsigned-immediate
    imms nbits check-unsigned-immediate opc
    [ 2encode-width dup ] 3dip {
        { 0b100110 23 }
        { R/ZR 0 }
        { R/ZR 5 }
        31
        22
        16
        10
        29
    } encode ;
PRIVATE>

: SBFM ( Rd Rn immr imms -- ) 0 bitfield ;
:  BFM ( Rd Rn immr imms -- ) 1 bitfield ;
: UBFM ( Rd Rn immr imms -- ) 2 bitfield ;

<PRIVATE
: bitfield-extract ( lsb width -- immr imms )
    dup 0 > [ immediate-error ] unless over + 1 - ;
PRIVATE>

: SBFX  ( Rd Rn lsb width -- ) bitfield-extract SBFM ;
: UBFX  ( Rd Rn lsb width -- ) bitfield-extract UBFM ;
: BFXIL ( Rd Rn lsb width -- ) bitfield-extract BFM ;

<PRIVATE
: ?max-width ( Rn n -- Rn n max-width )
    over encode-width 5 + [ check-unsigned-immediate ] keep ;
PRIVATE>

M: integer ASR ( Rd Rn shift -- ) ?max-width on-bits SBFM ;
M: integer LSR ( Rd Rn shift -- ) ?max-width on-bits UBFM ;

M:: integer LSL ( Rd Rn shift -- )
    Rn shift ?max-width 2nip :> nbits
    Rd Rn shift neg nbits bits shift bitnot nbits bits UBFM ;

<PRIVATE
: (BFIZ) ( Rn lsb width -- Rn immr imms )
    [ ?max-width ] dip 3dup spin [ 1 ] [ 2^ ] [ - ] tri* between?
    [ immediate-error ] unless [ neg ] [ bits ] [ 1 - ] tri* ;
PRIVATE>

: UBFIZ ( Rd Rn lsb width -- ) (BFIZ) UBFM ;
: SBFIZ ( Rd Rn lsb width -- ) (BFIZ) SBFM ;
: BFI   ( Rd Rn lsb width -- ) (BFIZ) BFM ;

: EXTR ( Rd Rn Rm lsb -- )
    ?max-width drop [ 3encode-width dup ] dip {
        { 0b100111 23 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        31
        22
        10
    } encode ;

M: integer ROR [ dup ] dip EXTR ;


<PRIVATE
: conditional-branch ( imm21 cond op -- )
    [ 4 check-unsigned-immediate ] dip
    [ 2 ?>> 19 check-signed-immediate ] 2dip {
        { 0b0101010 25 }
        5
        0
        4
    } encode ;
PRIVATE>

GENERIC#: B.cond 1 ( label/imm21 cond -- )
M: integer B.cond 0 conditional-branch ;
M: label B.cond [ 0 ] dip B.cond rc-relative-arm-b.cond/ldr label-fixup ;

: BEQ ( imm21 -- ) EQ B.cond ;
: BNE ( imm21 -- ) NE B.cond ;
: BHS ( imm21 -- ) HS B.cond ;
: BLO ( imm21 -- ) LO B.cond ;
: BVS ( imm21 -- ) VS B.cond ;
: BVC ( imm21 -- ) VC B.cond ;
: BHI ( imm21 -- ) HI B.cond ;
: BLS ( imm21 -- ) LS B.cond ;
: BGE ( imm21 -- ) GE B.cond ;
: BLT ( imm21 -- ) LT B.cond ;
: BGT ( imm21 -- ) GT B.cond ;
: BLE ( imm21 -- ) LE B.cond ;


<PRIVATE
: exception ( uimm16 opc op2 LL -- )
    [ 16 check-unsigned-immediate ] 3dip {
        { 0b11010100 24 }
        5
        21
        2
        0
    } encode ;
PRIVATE>

: BRK ( uimm16 -- ) 1 0 0 exception ;


<PRIVATE
: hint ( CRm op2 -- )
    {
        { 0b11010101000000110010 12 }
        { 0b11111 0 }
        8
        5
    } encode ;
PRIVATE>

: NOP ( -- ) 0 0 hint ;


<PRIVATE
: system-register-move ( Rt o0:op1:CRn:CRm:op2 L -- )
    {
        { 0b1101010100 22 }
        { X/ZR 0 }
        5
        21
    } encode ;
PRIVATE>

: MSR ( o0:op1:CRn:CRm:op2 Rt -- ) swap 0 system-register-move ;
: MRS ( Rt o0:op1:CRn:CRm:op2 -- ) 1 system-register-move ;


<PRIVATE
: unconditional-branch-reg ( Rn opc -- )
    {
        { 0b1101011 25 }
        { 0b11111 16 }
        { X/ZR 5 }
        21
    } encode ;
PRIVATE>

: BR    ( Xn -- ) 0 unconditional-branch-reg ;
: BLR   ( Xn -- ) 1 unconditional-branch-reg ;
<PRIVATE
: (RET) ( Xn -- ) 2 unconditional-branch-reg ;
PRIVATE>

: RET ( -- ) LR (RET) ;


<PRIVATE
: unconditional-branch-imm ( imm28 op -- )
    [ 2 ?>> 26 check-signed-immediate ] dip {
        { 0b00101 26 }
        0
        31
    } encode ;
PRIVATE>

GENERIC: B  ( label/imm28 -- )
GENERIC: BL ( label/imm28 -- )

M: integer B  0 unconditional-branch-imm ;
M: integer BL 1 unconditional-branch-imm ;

M: label B  0 B  rc-relative-arm-b label-fixup ;
M: label BL 0 BL rc-relative-arm-b label-fixup ;


! Pseudo load with immediate literal pool
: (LDR=) ( Rt -- class )
    [ 2 insns LDR ] [
        encode-width
        [ 2 + insns B ]
        [ 1 + insns 0 <array> % ]
        [ 0 = rc-absolute rc-absolute-cell ? ] tri
    ] bi ;

: LDR= ( Rt -- word class ) f swap (LDR=) ;

! literal load and call
: (LDR=BLR) ( -- class )
    temp 3 insns LDR
    temp BLR
    3 insns B
    8 0 <array> % rc-absolute-cell ;

: LDR=BLR ( -- dll class ) f (LDR=BLR) ;

! literal load, save context and call. The literal pool is
! separated from the call so codegen can record the gc map at the
! actual return address (right after the BLR) instead of past the
! embedded literal.
: (LDR=BLR*-call) ( -- ) IP0 3 insns LDR TRAMPOLINE BLR ;

: (LDR=BLR**-call) ( -- ) IP0 3 insns LDR TRAMPOLINE2 BLR ;

: (LDR=BLR-pool) ( word dll -- )
    3 insns B
    8 0 <array> % rc-absolute-cell rel-dlsym ;

: (LDR=BLR*) ( word dll -- ) (LDR=BLR*-call) (LDR=BLR-pool) ;

: LDR=BLR* ( word -- ) f (LDR=BLR*) ;

: (LDR=BLR**) ( word dll -- ) (LDR=BLR**-call) (LDR=BLR-pool) ;

! literal load and jump
: (LDR=BR) ( -- class )
    temp 2 insns LDR
    temp BR
    8 0 <array> % rc-absolute-cell ;

: LDR=BR ( -- word class ) f (LDR=BR) ;


<PRIVATE
: compare-and-branch ( Rt imm19 op -- )
    [ 1encode-width ] 2dip [ 2 ?>> 19 check-signed-immediate ] dip {
        { 0b011010 25 }
        { R/ZR 0 }
        31
        5
        24
    } encode ;
PRIVATE>

GENERIC: CBZ  ( Rt label/imm19 -- )
GENERIC: CBNZ ( Rt label/imm19 -- )

M: integer CBZ  0 compare-and-branch ;
M: integer CBNZ 1 compare-and-branch ;

M: label CBZ  [ 0 CBZ  ] dip rc-relative-arm-b.cond/ldr label-fixup ;
M: label CBNZ [ 0 CBNZ ] dip rc-relative-arm-b.cond/ldr label-fixup ;


<PRIVATE
: test-and-branch ( Rt imm6 imm14 op -- )
    [ ?max-width drop ] 2dip
    [ [ -5 shift ] [ 5 bits ] bi ] 2dip
    [ 2 ?>> 14 check-signed-immediate ] dip {
        { 0b011011 25 }
        { R/ZR 0 }
        31
        19
        5
        24
    } encode ;
PRIVATE>

: TBZ  ( Rt imm6 imm14 -- ) 0 test-and-branch ;
: TBNZ ( Rt imm6 imm14 -- ) 1 test-and-branch ;


<PRIVATE
: load-register-literal ( Rt imm19 opc VR -- )
    [ 2 ?>> 19 check-signed-immediate ] 2dip {
        { 0b011 27 }
        { /ZR 0 }
        5
        30
        26
    } encode ;
PRIVATE>

M: integer LDR over [ encode-width ] [ encode-type ] bi load-register-literal ;
M: integer LDRSW 2 0 load-register-literal ;


<PRIVATE
: load/store-pair ( Rt Rt2 offset L -- )
    [
        [ 2encode-width* ] dip >offset< dup 0 = [ drop 2 ] when
        [ reach reach 0 = [ 2/ ] when 2 + ?>> 7 check-signed-immediate ] dip
    ] dip {
        { 0b101 27 }
        { R/ZR/F 0 }
        { R/ZR/F 10 }
        30
        26
        { X/SP 5 }
        15
        23
        22
    } encode ;
PRIVATE>

: STP ( Rt Rt2 offset -- ) 0 load/store-pair ;
: LDP ( Rt Rt2 offset -- ) 1 load/store-pair ;


<PRIVATE
: load/store-register-unsigned-offset ( Rt size VR opc1 Rn offset L -- )
    {
        { 0b111 27 }
        { 0b01 24 }
        { n>> 0 }
        30
        26
        23
        { X/SP 5 }
        10
        22
    } encode ;

: ((load/store-register)) ( Rt size VR opc1 Rn offset type L -- )
    [ 9 check-signed-immediate ] 2dip {
        { 0b111 27 }
        { n>> 0 }
        30
        26
        23
        { X/SP 5 }
        12
        10
        22
    } encode ;
PRIVATE>

: LDUR ( Rt operand -- )
    [ dup encode-width** drop ] [ >offset< ] bi* 1 ((load/store-register)) ;

<PRIVATE
:: (load/store-register) ( Rt operand size VR opc1 sh L -- )
    operand >offset< :> ( Rn offset type )
    offset sh neg shift :> scaled-offset
    {
        [ type 0 = ]
        [ offset sh bits 0 = ]
        [ scaled-offset 12 bits scaled-offset = ]
    } 0&& [
        Rt size VR opc1 Rn scaled-offset L
        load/store-register-unsigned-offset
    ] [
        Rt size VR opc1 Rn offset type L
        ((load/store-register))
    ] if ;
PRIVATE>

M: offset STRB 0 0 0 0 0 (load/store-register) ;
M: offset LDRB 0 0 0 0 1 (load/store-register) ;

M: offset STRH 1 0 0 1 0 (load/store-register) ;
M: offset LDRH 1 0 0 1 1 (load/store-register) ;

! opc[0] (the L bit) selects a 32-bit (W) vs 64-bit (X) destination
! for signed loads, so take it from Rt rather than hardcoding X.
M:: offset LDRSB ( Rt operand -- )
    Rt operand 0 0 1 0 Rt encode-width 1 bitxor (load/store-register) ;
M:: offset LDRSH ( Rt operand -- )
    Rt operand 1 0 1 1 Rt encode-width 1 bitxor (load/store-register) ;
M: offset LDRSW 2 0 1 2 0 (load/store-register) ;

<PRIVATE
: load/store-register ( Rt operand L -- )
    [ over encode-width** ] dip (load/store-register) ;
PRIVATE>

M: offset STR 0 load/store-register ;
M: offset LDR 1 load/store-register ;

<PRIVATE
ERROR: unknown-c-type c-type ;
: encode-c-type ( c-type L -- size VR opc1 sh L )
    [ {
        { uchar      [ 0 0 0 0 ] }
        { char       [ 0 0 1 0 ] }
        { ushort     [ 1 0 0 1 ] }
        { short      [ 1 0 1 1 ] }
        { uint       [ 2 0 0 2 ] }
        { int        [ 2 0 1 2 ] }
        { ulonglong  [ 3 0 0 3 ] }
        { longlong   [ 3 0 0 3 ] }
        { int-rep    [ 3 0 0 3 ] }
        { tagged-rep [ 3 0 0 3 ] }
        { float      [ 2 1 0 2 ] }
        { float-rep  [ 2 1 0 2 ] }
        { half-rep   [ 1 1 0 1 ] }
        { bfloat-rep [ 1 1 0 1 ] }
        { double     [ 3 1 0 3 ] }
        { double-rep [ 3 1 0 3 ] }
        [ dup vector-rep? [ drop 0 1 1 4 ] [ unknown-c-type ] if ]
    } case ] dip reach reach [ 1 = ] both? [
        dup 0 = [ [ drop 0 ] 2dip ] when
        pick 1 = [ drop 0 ] when
    ] unless ;

: load/store-register* ( Rt operand c-type L -- )
    encode-c-type (load/store-register) ;
PRIVATE>

M: offset STR* 0 load/store-register* ;
M: offset LDR* 1 load/store-register* ;

<PRIVATE
: amount/size>S ( amount size -- S )
    {
        { [ over 0 = ] [ 2drop 0 ] }
        { [ 2dup = ] [ 2drop 1 ] }
        [ scaling-error ]
    } cond ;

:: (load/store-register-register) ( Rt operand size VR opc1 sh L -- )
    operand >offset< :> ( Rn offset type )
    offset >operand< :> ( Rm option amount )
    ! Q registers encode size=0, but their scaled index shifts by four.
    Rt Rn Rm option amount sh amount/size>S type size VR opc1 L {
        { 0b111 27 }
        { 0b1 21 }
        { n>> 0 }
        { X/SP 5 }
        { R/ZR 16 }
        13
        12
        10
        30
        26
        23
        22
    } encode ;
PRIVATE>

M: register-offset STRB 0 0 0 0 0 (load/store-register-register) ;
M: register-offset LDRB 0 0 0 0 1 (load/store-register-register) ;

M: register-offset STRH 1 0 0 1 0 (load/store-register-register) ;
M: register-offset LDRH 1 0 0 1 1 (load/store-register-register) ;

M:: register-offset LDRSB ( Rt operand -- )
    Rt operand 0 0 1 0 Rt encode-width 1 bitxor (load/store-register-register) ;
M:: register-offset LDRSH ( Rt operand -- )
    Rt operand 1 0 1 1 Rt encode-width 1 bitxor (load/store-register-register) ;
M: register-offset LDRSW 2 0 1 2 0 (load/store-register-register) ;

<PRIVATE
: load/store-register-register ( Rt operand L -- )
    [ over encode-width** ] dip (load/store-register-register) ;
PRIVATE>

M: register-offset STR 0 load/store-register-register ;
M: register-offset LDR 1 load/store-register-register ;

<PRIVATE
: load/store-register-register* ( Rt operand c-type L -- )
    encode-c-type (load/store-register-register) ;
PRIVATE>

M: register-offset STR* 0 load/store-register-register* ;
M: register-offset LDR* 1 load/store-register-register* ;


<PRIVATE
: data-processing-2-sources ( Rd Rn Rm opcode -- )
    [ 3encode-width ] dip {
        { 0b11010110 21 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        31
        10
    } encode ;
PRIVATE>

: UDIV ( Rd Rn Rm -- ) 0b000010 data-processing-2-sources ;
: SDIV ( Rd Rn Rm -- ) 0b000011 data-processing-2-sources ;
<PRIVATE
: LSLV ( Rd Rn Rm -- ) 0b001000 data-processing-2-sources ;
: LSRV ( Rd Rn Rm -- ) 0b001001 data-processing-2-sources ;
: ASRV ( Rd Rn Rm -- ) 0b001010 data-processing-2-sources ;
: RORV ( Rd Rn Rm -- ) 0b001011 data-processing-2-sources ;
PRIVATE>

M: register LSL LSLV ;
M: register LSR LSRV ;
M: register ASR ASRV ;
M: register ROR RORV ;


<PRIVATE
: data-processing-1-source ( Rd Rn opcode -- )
    [ 2encode-width ] dip {
        { 0b1011010110 21 }
        { R/ZR 0 }
        { R/ZR 5 }
        31
        10
    } encode ;
PRIVATE>

: RBIT ( Rd Rn -- ) 0b000000 data-processing-1-source ;
: REV16 ( Rd Rn -- ) 0b000001 data-processing-1-source ;
: REV32 ( Xd Xn -- )
    [ check-64-bit ] bi@ 0b000010 data-processing-1-source ;
: REV ( Rd Rn -- ) dup encode-width 2 + data-processing-1-source ;

: CLZ ( Rd Rn -- ) 0b000100 data-processing-1-source ;
: CLS ( Rd Rn -- ) 0b000101 data-processing-1-source ;


<PRIVATE
: logical-shifted-register ( Rd Rn operand opc N -- )
    [ >operand< [ 3encode-width ] 2dip ] 2dip {
        { 0b01010 24 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        31
        22
        10
        29
        21
    } encode ;
: logical-register ( Rd Rn Rm opc N -- )
    [ 3encode-width ] 2dip {
        { 0b01010 24 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        31
        29
        21
    } encode ;
PRIVATE>

M: shifted-register AND  0 0 logical-shifted-register ;
M: shifted-register BIC  0 1 logical-shifted-register ;
M: shifted-register ORR  1 0 logical-shifted-register ;
M: shifted-register ORN  1 1 logical-shifted-register ;
M: shifted-register EOR  2 0 logical-shifted-register ;
M: shifted-register EON  2 1 logical-shifted-register ;
M: shifted-register ANDS 3 0 logical-shifted-register ;
M: shifted-register BICS 3 1 logical-shifted-register ;

M: register AND  0 0 logical-register ;
M: register BIC  0 1 logical-register ;
M: register ORR  1 0 logical-register ;
M: register ORN  1 1 logical-register ;
M: register EOR  2 0 logical-register ;
M: register EON  2 1 logical-register ;
M: register ANDS 3 0 logical-register ;
M: register BICS 3 1 logical-register ;

M: register MOV ( Rd register -- )
    2dup [ stack-register? ] either?
    [ 0 ADD ] [ insert-zero-register* ORR ] if ;

: MVN ( Rd operand -- ) insert-zero-register* ORN ;


<PRIVATE
: add/sub-shifted-register ( Rd Rn operand op -- )
    [ >operand< [ dup 3 = [ immediate-error ] when ] dip ] dip
    [ 3encode-width ] 3dip {
        { 0b01011 24 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        31
        22
        10
        29
    } encode ;
PRIVATE>

M: shifted-register ADD  0 add/sub-shifted-register ;
M: shifted-register ADDS 1 add/sub-shifted-register ;
M: shifted-register SUB  2 add/sub-shifted-register ;
M: shifted-register SUBS 3 add/sub-shifted-register ;


<PRIVATE
! The extended form takes its sf from Rd/Rn. A 64-bit operation may
! extend either Wm or Xm, while a 32-bit operation can only consume Wm.
ERROR: extended-register-width-mismatch Rd Rn Rm ;
:: ext-encode-width ( Rd Rn Rm -- Rd Rn Rm w )
    Rd Rn 2encode-width 2nip :> w
    Rm encode-width w > [ Rd Rn Rm extended-register-width-mismatch ] when
    Rd Rn Rm w ;

: add/sub-extended-register ( Rd Rn operand op -- )
    [ >operand< ] dip [ ext-encode-width ] 3dip {
        { 0b01011001 21 }
        { R 0 }
        { R/SP 5 }
        { R/ZR 16 }
        31
        13
        10
        29
    } encode ;
PRIVATE>

M: extended-register ADD  [ check-stack-register ] 2dip 0 add/sub-extended-register ;
M: extended-register ADDS [ check-zero-register  ] 2dip 1 add/sub-extended-register ;
M: extended-register SUB  [ check-stack-register ] 2dip 2 add/sub-extended-register ;
M: extended-register SUBS [ check-zero-register  ] 2dip 3 add/sub-extended-register ;


<PRIVATE
: add/sub-carry ( Rd Rn Rm op -- )
    [ 3encode-width ] dip {
        { 0b11010000 21 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        31
        29
    } encode ;
PRIVATE>

: ADC  ( Rd Rn Rm -- ) 0 add/sub-carry ;
: ADCS ( Rd Rn Rm -- ) 1 add/sub-carry ;
: SBC  ( Rd Rn Rm -- ) 2 add/sub-carry ;
: SBCS ( Rd Rn Rm -- ) 3 add/sub-carry ;
: NGC  ( Rd Rm -- ) insert-zero-register* SBC ;
: NGCS ( Rd Rm -- ) insert-zero-register* SBCS ;


<PRIVATE
: conditional-compare ( Rn operand sf nzcv cond immediate op -- )
    [ [ 4 check-unsigned-immediate ] bi@ ] 2dip {
        { 0b11010010 21 }
        { 0b1 29 }
        { R/ZR 5 }
        16
        31
        0
        12
        11
        30
    } encode ;
PRIVATE>

GENERIC#: CCMN 2 ( Rn operand nzcv cond -- )
GENERIC#: CCMP 2 ( Rn operand nzcv cond -- )

M: register CCMN [ 2encode-width [ R/ZR ] dip ] 2dip 0 0 conditional-compare ;
M: register CCMP [ 2encode-width [ R/ZR ] dip ] 2dip 0 1 conditional-compare ;
M: integer CCMN [ [ 1encode-width ] dip 5 check-unsigned-immediate swap ] 2dip 1 0 conditional-compare ;
M: integer CCMP [ [ 1encode-width ] dip 5 check-unsigned-immediate swap ] 2dip 1 1 conditional-compare ;


<PRIVATE
: conditional-select ( Rd Rn Rm cond op op2 -- )
    [ 4 check-unsigned-immediate ] 2dip
    [ 3encode-width ] 3dip {
        { 0b11010100 21 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        31
        12
        30
        10
    } encode ;
PRIVATE>

: CSEL  ( Rd Rn Rm cond -- ) 0 0 conditional-select ;
: CSINC ( Rd Rn Rm cond -- ) 0 1 conditional-select ;
: CSINV ( Rd Rn Rm cond -- ) 1 0 conditional-select ;
: CSNEG ( Rd Rn Rm cond -- ) 1 1 conditional-select ;


<PRIVATE
: data-processing-3-sources ( Rd Rn Rm Ra op -- )
    [ 4encode-width ] dip {
        { 0b11011 24 }
        { R/ZR 0 }
        { R/ZR 5 }
        { R/ZR 16 }
        { R/ZR 10 }
        31
        15
    } encode ;
PRIVATE>

: MADD ( Rd Rn Rm Ra -- ) 0 data-processing-3-sources ;
: MSUB ( Rd Rn Rm Ra -- ) 1 data-processing-3-sources ;

: MUL ( Rd Rn Rm -- ) dup >zero-register MADD ;
: MNEG ( Rd Rn Rm -- ) dup >zero-register MSUB ;

<PRIVATE
: multiply-long ( Xd Wn Wm Xa U op -- )
    {
        { 0b10011011 24 }
        { 0b1 21 }
        { X/ZR 0 }
        { W/ZR 5 }
        { W/ZR 16 }
        { X/ZR 10 }
        23
        15
    } encode ;
PRIVATE>

: SMADDL ( Xd Wn Wm Xa -- ) 0 0 multiply-long ;
: SMSUBL ( Xd Wn Wm Xa -- ) 0 1 multiply-long ;
: UMADDL ( Xd Wn Wm Xa -- ) 1 0 multiply-long ;
: UMSUBL ( Xd Wn Wm Xa -- ) 1 1 multiply-long ;
! SMULL/UMULL already name the SIMD forms below.
: SMULLs  ( Xd Wn Wm -- ) XZR SMADDL ;
: SMNEGL  ( Xd Wn Wm -- ) XZR SMSUBL ;
: UMULLs  ( Xd Wn Wm -- ) XZR UMADDL ;
: UMNEGL  ( Xd Wn Wm -- ) XZR UMSUBL ;

<PRIVATE
: data-processing-3-sources* ( Xd Xn Xm op -- )
    {
        { 0b1 31 }
        { 0b11011 24 }
        { 0b11111 10 }
        { X/ZR 0 }
        { X/ZR 5 }
        { X/ZR 16 }
        21
    } encode ;
PRIVATE>

: SMULH ( Xd Xn Xm -- ) 2 data-processing-3-sources* ;
: UMULH ( Xd Xn Xm -- ) 6 data-processing-3-sources* ;


:: FMOVgen ( Rd Rn -- )
    Rn general-register? :> gpr>fp?
    gpr>fp? [ Rn Rd ] [ Rd Rn ] if
    [ encode-width ] [ encode-width*** ] bi* :> ( sf ftype )
    sf ftype = [ Rd Rn 2array register-width-mismatch ] unless
    Rd Rn sf ftype gpr>fp? 7 6 ? {
        { 0b11110 24 }
        { 0b1 21 }
        { R/ZR/F 0 }
        { R/ZR/F 5 }
        31
        22
        16
    } encode ;

: FMOVr ( Rd Rn -- )
    2encode-width*** {
        { 0b11110 24 }
        { 0b1 21 }
        { 0b10000 10 }
        { F 0 }
        { F 5 }
        22
    } encode ;

: FMOV ( Rd Rn -- ) 2dup [ general-register? ] either? [ FMOVgen ] [ FMOVr ] if ;


: FCVTZSsi ( Rd Rn -- )
    [ 1encode-width ] [ 1encode-width*** ] bi* {
        { 0b11110 24 }
        { 0b1 21 }
        { 0b11 19 }
        { 0b000 16 }
        { R/ZR 0 }
        31
        { F 5 }
        22
    } encode ;

: SCVTFsi ( Rd Rn -- )
    [ 1encode-width*** ] [ 1encode-width ] bi* {
        { 0b11110 24 }
        { 0b1 21 }
        { 0b00 19 }
        { 0b010 16 }
        { F 0 }
        22
        { R/ZR 5 }
        31
    } encode ;

<PRIVATE
: fp-data-processing-1-source ( Rd Rn ftype opc op -- )
    {
        { 0b11110 24 }
        { 0b1 21 }
        { 0b10000 10 }
        { F 0 }
        { F 5 }
        22
        15
        17
    } encode ;
PRIVATE>

: FABSs  ( Rd Rn -- ) 2encode-width*** 1 0 fp-data-processing-1-source ;
: FSQRTs ( Rd Rn -- ) 2encode-width*** 3 0 fp-data-processing-1-source ;

: FCVT ( Rd Rn -- ) 2dup [ encode-width*** ] bi@ swap 1 fp-data-processing-1-source ;


<PRIVATE
: fp-compare ( Rn Rm opcode -- )
    [ 2encode-width*** ] dip {
        { 0b11110 24 }
        { 0b1 21 }
        { 0b1000 10 }
        { F 5 }
        { F 16 }
        22
        4
    } encode ;
PRIVATE>

: FCMP  ( Rn Rm -- ) 0 fp-compare ;
: FCMPE ( Rn Rm -- ) 1 fp-compare ;


: FCSEL ( Rd Rn Rm cond -- )
    [ 3encode-width*** ] [ 4 check-unsigned-immediate ] bi* {
        { 0b11110 24 }
        { 0b1 21 }
        { 0b11 10 }
        { F 0 }
        { F 5 }
        { F 16 }
        22
        12
    } encode ;


<PRIVATE
: fp-data-processing-2-sources ( Rd Rn Rm opcode -- )
    [ 3encode-width*** ] dip {
        { 0b11110 24 }
        { 0b1 21 }
        { 0b10 10 }
        { F 0 }
        { F 5 }
        { F 16 }
        22
        12
    } encode ;
PRIVATE>

: FMULs   ( Rd Rn Rm -- ) 0 fp-data-processing-2-sources ;
: FDIVs   ( Rd Rn Rm -- ) 1 fp-data-processing-2-sources ;
: FADDs   ( Rd Rn Rm -- ) 2 fp-data-processing-2-sources ;
: FSUBs   ( Rd Rn Rm -- ) 3 fp-data-processing-2-sources ;
: FMAXs   ( Rd Rn Rm -- ) 4 fp-data-processing-2-sources ;
: FMINs   ( Rd Rn Rm -- ) 5 fp-data-processing-2-sources ;
: FMAXNMs ( Rd Rn Rm -- ) 6 fp-data-processing-2-sources ;
: FMINNMs ( Rd Rn Rm -- ) 7 fp-data-processing-2-sources ;

<PRIVATE
: simd-table-lookup ( Rd Rn Rm op2 len op -- )
    {
        { 0b1001110 24 }
        { V 0 }
        { V 5 }
        { V 16 }
        22
        13
        12
    } encode ;
PRIVATE>

: TBL ( Rd Rn Rm -- ) 0 0 0 simd-table-lookup ;
: TBX ( Rd Rn Rm -- ) 0 0 1 simd-table-lookup ;


<PRIVATE
: simd-permute ( Rd Rn Rm shape opcode -- )
    dupd {
        { 0b001110 24 }
        { 0b10 10 }
        { V 0 }
        { V 5 }
        { V 16 }
        { Q 30 }
        { size 22 }
        12
    } encode ;
PRIVATE>

: UZP1 ( Rd Rn Rm shape -- ) 0b001 simd-permute ;
: TRN1 ( Rd Rn Rm shape -- ) 0b010 simd-permute ;
: ZIP1 ( Rd Rn Rm shape -- ) 0b011 simd-permute ;
: UZP2 ( Rd Rn Rm shape -- ) 0b101 simd-permute ;
: TRN2 ( Rd Rn Rm shape -- ) 0b110 simd-permute ;
: ZIP2 ( Rd Rn Rm shape -- ) 0b111 simd-permute ;


<PRIVATE
: simd-extract ( Rd Rn Rm uimm4 shape op2 -- )
    {
        { 0b101110 24 }
        { V 0 }
        { V 5 }
        { V 16 }
        11
        { Q 30 }
        22
    } encode ;
PRIVATE>

: EXT ( Rd Rn Rm uimm4 shape -- )
    [ Q 1 = 4 3 ? check-unsigned-immediate ] keep 0 simd-extract ;


<PRIVATE
: simd-copy ( Rd Rn imm5 Q imm4 op -- )
    {
        { 0b01110000 21 }
        { 0b1 10 }
        { n>> 0 }
        { n>> 5 }
        16
        30
        11
        29
    } encode ;
PRIVATE>

GENERIC: INS ( dst src -- )

M: general-register INS
    [ >vector-element< ] dip -rot [ 1 + shift ] [ 2^ bitor ] bi 1 0b0011 0 simd-copy ;

ERROR: element-size-mismatch size1 size2 ;
M: vector-element INS
    [ >vector-element< ] bi@ [ -rot ] 2dip pick over = [ element-size-mismatch ] unless
    [ [ 1 + shift ] [ 2^ bitor ] bi 1 ] [ shift ] 2bi* 1 simd-copy ;

GENERIC#: DUP 1 ( Rd Rn/element shape -- )

M: vector-element DUP
    [ >vector-element< [ 1 + shift ] [ 2^ bitor ] bi ] [ Q>> ] bi* 0 0 simd-copy ;

M: general-register DUP [ size>> 2^ ] [ Q>> ] bi 1 0 simd-copy ;

: SMOV ( Rd element -- )
    >vector-element< [ 1 + shift ] [ 2^ bitor ] bi pick encode-width 0b0101 0 simd-copy ;

: UMOV ( Rd element -- )
    >vector-element< [ 1 + shift ] [ 2^ bitor ] [ 1 + -2 shift ] tri 0b0111 0 simd-copy ;


<PRIVATE
: simd-2-misc ( Rd Rn shape U opcode Q -- )
    {
        { 0b01110 24 }
        { 0b10000 17 }
        { 0b10 10 }
        { V 0 }
        { V 5 }
        { size 22 }
        29
        12
        30
    } encode ;

! The element-preserving members take Q from the arrangement; the
! narrowing members (SQXTN etc.) use Q to pick the low/high half.
: simd-2-misc-elt ( Rd Rn shape U opcode -- ) pick Q simd-2-misc ;
PRIVATE>

: REV64v  ( Rd Rn shape -- ) 0 0b00000 simd-2-misc-elt ;
: REV32v  ( Rd Rn shape -- ) 1 0b00000 simd-2-misc-elt ;
: REV16v  ( Rd Rn shape -- ) 0 0b00001 simd-2-misc-elt ;
: UADDLP  ( Rd Rn shape -- ) 1 0b00010 simd-2-misc-elt ;
: CLZv    ( Rd Rn shape -- ) 1 0b00100 simd-2-misc-elt ;
: RBITv   ( Rd Rn -- ) 8H 1 0b00101 simd-2-misc-elt ;
: CNTv    ( Rd Rn shape -- ) 0 0b00101 simd-2-misc-elt ;
: ABSv    ( Rd Rn shape -- ) 0 0b01011 simd-2-misc-elt ;
: CMLT    ( Rd Rn shape -- ) 0 0b01010 simd-2-misc-elt ;
: SQXTN   ( Rd Rn shape -- ) 0 0b10100 0 simd-2-misc ;
: SQXTN2  ( Rd Rn shape -- ) 0 0b10100 1 simd-2-misc ;
: MVNv    ( Rd Rn shape -- ) 1 0b00101 simd-2-misc-elt ;
: NEGv    ( Rd Rn shape -- ) 1 0b01011 simd-2-misc-elt ;
: SQXTUN  ( Rd Rn shape -- ) 1 0b10010 0 simd-2-misc ;
: SQXTUN2 ( Rd Rn shape -- ) 1 0b10010 1 simd-2-misc ;
: SHLL    ( Rd Rn shape -- ) 1 0b10011 0 simd-2-misc ;
: SHLL2   ( Rd Rn shape -- ) 1 0b10011 1 simd-2-misc ;
: UQXTN   ( Rd Rn shape -- ) 1 0b10100 0 simd-2-misc ;
: UQXTN2  ( Rd Rn shape -- ) 1 0b10100 1 simd-2-misc ;

<PRIVATE
: simd-2-misc* ( Rd Rn shape U size1 opcode Q -- )
    {
        { 0b01110 24 }
        { 0b10000 17 }
        { 0b10 10 }
        { V 0 }
        { V 5 }
        { sz 22 }
        29
        23
        12
        30
    } encode ;

: simd-2-misc*-elt ( Rd Rn shape U size1 opcode -- ) reach Q simd-2-misc* ;

! FCVTL encodes the destination precision, but takes the source arrangement
! like the other widening instructions (4H -> 4S, 2S -> 2D).
: simd-fp-widen-shape ( shape -- shape' ) size>> 1 + 1 <vector-shape> ;
PRIVATE>

: FCVTN    ( Rd Rn shape -- ) 0 0 0b10110 0 simd-2-misc* ;
: FCVTL    ( Rd Rn shape -- ) simd-fp-widen-shape 0 0 0b10111 0 simd-2-misc* ;
: FCVTL2   ( Rd Rn shape -- ) simd-fp-widen-shape 0 0 0b10111 1 simd-2-misc* ;
: FRINTNv ( Rd Rn shape -- ) 0 0 0b11000 simd-2-misc*-elt ;
: FRINTMv ( Rd Rn shape -- ) 0 0 0b11001 simd-2-misc*-elt ;
: FRINTPv ( Rd Rn shape -- ) 0 1 0b11000 simd-2-misc*-elt ;
: FRINTZv ( Rd Rn shape -- ) 0 1 0b11001 simd-2-misc*-elt ;
: FRINTAv ( Rd Rn shape -- ) 1 0 0b11000 simd-2-misc*-elt ;
: FCVTZUvi ( Rd Rn shape -- ) 1 1 0b11011 simd-2-misc*-elt ;
: SCVTFvi  ( Rd Rn shape -- ) 0 0 0b11101 simd-2-misc*-elt ;
: FABSv    ( Rd Rn shape -- ) 0 1 0b01111 simd-2-misc*-elt ;
: UCVTFvi  ( Rd Rn shape -- ) 1 0 0b11101 simd-2-misc*-elt ;
: FCVTZSvi ( Rd Rn shape -- ) 0 1 0b11011 simd-2-misc*-elt ;
: FSQRTv   ( Rd Rn shape -- ) 1 1 0b11111 simd-2-misc*-elt ;


<PRIVATE
: simd-across-lanes ( Rd Rn shape U opcode -- )
    [ dup ] 2dip {
        { 0b01110 24 }
        { 0b11000 17 }
        { 0b10 10 }
        { V 0 }
        { V 5 }
        { Q 30 }
        { size 22 }
        29
        12
    } encode ;
PRIVATE>

: ADDV   ( Rd Rn shape -- ) 0 0b11011 simd-across-lanes ;
: SMAXV  ( Rd Rn shape -- ) 0 0b01010 simd-across-lanes ;
: SMINV  ( Rd Rn shape -- ) 0 0b11010 simd-across-lanes ;
: UADDLV ( Rd Rn shape -- ) 1 0b00011 simd-across-lanes ;
: UMAXV  ( Rd Rn shape -- ) 1 0b01010 simd-across-lanes ;
: UMINV  ( Rd Rn shape -- ) 1 0b11010 simd-across-lanes ;

<PRIVATE
: simd-fp-across-lanes ( Rd Rn shape U o0 opcode -- )
    [ dup ] 3dip {
        { 0b01110 24 }
        { 0b11000 17 }
        { 0b10 10 }
        { V 0 }
        { V 5 }
        { Q 30 }
        { sz 22 }
        29
        23
        12
    } encode ;

: simd-fp-scalar-pairwise ( Rd Rn shape U o0 opcode -- )
    {
        { 0b01 30 }
        { 0b11110 24 }
        { 0b11000 17 }
        { 0b10 10 }
        { V 0 }
        { V 5 }
        { sz 22 }
        29
        23
        12
    } encode ;
PRIVATE>

: FMAXNMV ( Rd Rn shape -- ) 1 0 0b01100 simd-fp-across-lanes ;
: FMINNMV ( Rd Rn shape -- ) 1 1 0b01100 simd-fp-across-lanes ;
: FMAXNMP ( Rd Rn shape -- ) 1 0 0b01100 simd-fp-scalar-pairwise ;
: FMINNMP ( Rd Rn shape -- ) 1 1 0b01100 simd-fp-scalar-pairwise ;


<PRIVATE
: simd-3-different ( Rd Rn Rm size U opcode Q -- )
    {
        { 0b01110 24 }
        { 0b1 21 }
        { V 0 }
        { V 5 }
        { V 16 }
        { size 22 }
        29
        12
        30
    } encode ;
PRIVATE>

: SMULL  ( Rd Rn Rm shape -- ) 0 0b1100 0 simd-3-different ;
: SMULL2 ( Rd Rn Rm shape -- ) 0 0b1100 1 simd-3-different ;
: UMULL  ( Rd Rn Rm shape -- ) 1 0b1100 0 simd-3-different ;
: UMULL2 ( Rd Rn Rm shape -- ) 1 0b1100 1 simd-3-different ;


<PRIVATE
: simd-3-same ( Rd Rn Rm shape U opcode -- )
    [ dup ] 2dip {
        { 0b01110 24 }
        { 0b1 21 }
        { 0b1 10 }
        { V 0 }
        { V 5 }
        { V 16 }
        { Q 30 }
        { size 22 }
        29
        11
    } encode ;
PRIVATE>

: SQADD  ( Rd Rn Rm shape -- ) 0 0b00001 simd-3-same ;
: SRHADD ( Rd Rn Rm shape -- ) 0 0b00010 simd-3-same ;
: SQSUB  ( Rd Rn Rm shape -- ) 0 0b00101 simd-3-same ;
: CMGT   ( Rd Rn Rm shape -- ) 0 0b00110 simd-3-same ;
: CMGE   ( Rd Rn Rm shape -- ) 0 0b00111 simd-3-same ;
: SSHL   ( Rd Rn Rm shape -- ) 0 0b01000 simd-3-same ;
: SMAX   ( Rd Rn Rm shape -- ) 0 0b01100 simd-3-same ;
: SMIN   ( Rd Rn Rm shape -- ) 0 0b01101 simd-3-same ;
: SABD   ( Rd Rn Rm shape -- ) 0 0b01110 simd-3-same ;
: ADDv   ( Rd Rn Rm shape -- ) 0 0b10000 simd-3-same ;
: MLAv   ( Rd Rn Rm shape -- ) 0 0b10010 simd-3-same ;
: MULv   ( Rd Rn Rm shape -- ) 0 0b10011 simd-3-same ;
: ADDP   ( Rd Rn Rm shape -- ) 0 0b10111 simd-3-same ;
: URHADD ( Rd Rn Rm shape -- ) 1 0b00010 simd-3-same ;
: UQADD  ( Rd Rn Rm shape -- ) 1 0b00001 simd-3-same ;
: UQSUB  ( Rd Rn Rm shape -- ) 1 0b00101 simd-3-same ;
: CMHI   ( Rd Rn Rm shape -- ) 1 0b00110 simd-3-same ;
: CMHS   ( Rd Rn Rm shape -- ) 1 0b00111 simd-3-same ;
: USHL   ( Rd Rn Rm shape -- ) 1 0b01000 simd-3-same ;
: UMAX   ( Rd Rn Rm shape -- ) 1 0b01100 simd-3-same ;
: UMIN   ( Rd Rn Rm shape -- ) 1 0b01101 simd-3-same ;
: UABD   ( Rd Rn Rm shape -- ) 1 0b01110 simd-3-same ;
: SUBv   ( Rd Rn Rm shape -- ) 1 0b10000 simd-3-same ;
: CMEQ   ( Rd Rn Rm shape -- ) 1 0b10001 simd-3-same ;

<PRIVATE
: simd-3-same* ( Rd Rn Rm shape U size1 opcode -- )
    [ dup ] 3dip {
        { 0b01110 24 }
        { 0b1 21 }
        { 0b1 10 }
        { V 0 }
        { V 5 }
        { V 16 }
        { Q 30 }
        { sz 22 }
        29
        23
        11
    } encode ;
PRIVATE>

: FMAXNMv ( Rd Rn Rm shape -- ) 0 0 0b11000 simd-3-same* ;
: FMLAv   ( Rd Rn Rm shape -- ) 0 0 0b11001 simd-3-same* ;
: FADDv   ( Rd Rn Rm shape -- ) 0 0 0b11010 simd-3-same* ;
: FCMEQ   ( Rd Rn Rm shape -- ) 0 0 0b11100 simd-3-same* ;
: FMINNMv ( Rd Rn Rm shape -- ) 0 1 0b11000 simd-3-same* ;
: FSUBv   ( Rd Rn Rm shape -- ) 0 1 0b11010 simd-3-same* ;
: FADDP   ( Rd Rn Rm shape -- ) 1 0 0b11010 simd-3-same* ;
: FMULv   ( Rd Rn Rm shape -- ) 1 0 0b11011 simd-3-same* ;
: FCMGE   ( Rd Rn Rm shape -- ) 1 0 0b11100 simd-3-same* ;
: FDIVv   ( Rd Rn Rm shape -- ) 1 0 0b11111 simd-3-same* ;
: FCMGT   ( Rd Rn Rm shape -- ) 1 1 0b11100 simd-3-same* ;

<PRIVATE
: simd-3-same** ( Rd Rn Rm shape U size -- )
    {
        { 0b01110 24 }
        { 0b1 21 }
        { 0b00011 11 }
        { 0b1 10 }
        { V 0 }
        { V 5 }
        { V 16 }
        { Q 30 }
        29
        22
    } encode ;
PRIVATE>

: ANDv ( Rd Rn Rm shape -- ) 0 0 simd-3-same** ;
: BICv ( Rd Rn Rm shape -- ) 0 1 simd-3-same** ;
: ORRv ( Rd Rn Rm shape -- ) 0 2 simd-3-same** ;
: ORNv ( Rd Rn Rm shape -- ) 0 3 simd-3-same** ;
: EORv ( Rd Rn Rm shape -- ) 1 0 simd-3-same** ;
: BSLv ( Rd Rn Rm shape -- ) 1 1 simd-3-same** ;

: MOVv ( Rd Rn shape -- ) dupd ORRv ;


<PRIVATE
: (simd-shift-by-imm) ( Rd Rn immhimmb Q U opcode -- )
    {
        { 0b011110 23 }
        { 0b1 10 }
        { V 0 }
        { V 5 }
        16
        30
        29
        11
    } encode ;

: simd-shift-by-imm ( Rd Rn imm shape Q U opcode -- )
    [ size>> 3 + 2^ bitor ] 3dip (simd-shift-by-imm) ;

: simd-shift-by-imm* ( Rd Rn imm shape Q U opcode -- )
    [ size>> 3 + 2^ [ swap - ] [ bitor ] bi ] 3dip
    (simd-shift-by-imm) ;
PRIVATE>

: SSHR   ( Rd Rn imm shape -- ) dup Q>> 0 0b00000 simd-shift-by-imm* ;
: SHL    ( Rd Rn imm shape -- ) dup Q>> 0 0b01010 simd-shift-by-imm  ;
: SSHLL  ( Rd Rn imm shape -- )       0 0 0b10100 simd-shift-by-imm  ;
: SSHLL2 ( Rd Rn imm shape -- )       1 0 0b10100 simd-shift-by-imm  ;
: SHRN   ( Rd Rn imm shape -- )       0 0 0b10000 simd-shift-by-imm* ;
: SHRN2  ( Rd Rn imm shape -- )       1 0 0b10000 simd-shift-by-imm* ;
: USHR   ( Rd Rn imm shape -- ) dup Q>> 1 0b00000 simd-shift-by-imm* ;
: USHLL  ( Rd Rn imm shape -- )       0 1 0b10100 simd-shift-by-imm  ;
: USHLL2 ( Rd Rn imm shape -- )       1 1 0b10100 simd-shift-by-imm  ;

: SXTL  ( Rd Rn shape -- ) [ 0 ] dip SSHLL ;
: SXTL2 ( Rd Rn shape -- ) [ 0 ] dip SSHLL2 ;
: UXTL  ( Rd Rn shape -- ) [ 0 ] dip USHLL ;
: UXTL2 ( Rd Rn shape -- ) [ 0 ] dip USHLL2 ;

! Optional Advanced SIMD extensions. These fixed arrangements deliberately
! expose only the 128-bit forms used by the guarded vector kernels.
<PRIVATE
: neon-extension-3 ( Rd Rn Rm opcode -- )
    { { V 0 } { V 5 } { V 16 } 0 } encode ;
: neon-extension-2 ( Rd Rn opcode -- )
    { { V 0 } { V 5 } 0 } encode ;
PRIVATE>
: SDOT ( Rd Rn Rm -- ) 0x4e809400 neon-extension-3 ;
: UDOT ( Rd Rn Rm -- ) 0x6e809400 neon-extension-3 ;
: USDOT ( Rd Rn Rm -- ) 0x4e809c00 neon-extension-3 ;
: SMMLA ( Rd Rn Rm -- ) 0x4e80a400 neon-extension-3 ;
: UMMLA ( Rd Rn Rm -- ) 0x6e80a400 neon-extension-3 ;
: USMMLA ( Rd Rn Rm -- ) 0x4e80ac00 neon-extension-3 ;
: BFDOT ( Rd Rn Rm -- ) 0x6e40fc00 neon-extension-3 ;
: BFMMLA ( Rd Rn Rm -- ) 0x6e40ec00 neon-extension-3 ;
: FADDHv ( Rd Rn Rm -- ) 0x4e401400 neon-extension-3 ;
: FSUBHv ( Rd Rn Rm -- ) 0x4ec01400 neon-extension-3 ;
: FMULHv ( Rd Rn Rm -- ) 0x6e401c00 neon-extension-3 ;
: FDIVHv ( Rd Rn Rm -- ) 0x6e403c00 neon-extension-3 ;
: FMLAHv ( Rd Rn Rm -- ) 0x4e400c00 neon-extension-3 ;
: FMINNMHv ( Rd Rn Rm -- ) 0x4ec00400 neon-extension-3 ;
: FMAXNMHv ( Rd Rn Rm -- ) 0x4e400400 neon-extension-3 ;
: FCMEQHv ( Rd Rn Rm -- ) 0x4e402400 neon-extension-3 ;
: FCMGTHv ( Rd Rn Rm -- ) 0x6ec02400 neon-extension-3 ;
: FCMGEHv ( Rd Rn Rm -- ) 0x6e402400 neon-extension-3 ;
: FSQRTHv ( Rd Rn -- ) 0x6ef9f800 neon-extension-2 ;
: FCVTLH ( Rd Rn -- ) 0x0e217800 neon-extension-2 ;
: FCVTLH2 ( Rd Rn -- ) 0x4e217800 neon-extension-2 ;
: FCVTNH ( Rd Rn -- ) 0x0e216800 neon-extension-2 ;
: FCVTNH2 ( Rd Rn -- ) 0x4e216800 neon-extension-2 ;
: BFCVTN ( Rd Rn -- ) 0x0ea16800 neon-extension-2 ;
: BFCVTN2 ( Rd Rn -- ) 0x4ea16800 neon-extension-2 ;

! Baseline A64 memory ordering. Address operands are bare X registers or SP;
! these instructions have no displacement, indexing, or writeback forms.
<PRIVATE
:: ordered-memory ( Rt Rn size opcode -- )
    Rt R/ZR Rn X/SP size opcode {
        { 0b001000 24 }
        0 5 30 10
    } encode ;

:: ordered-memory-word ( Rt Rn opcode -- )
    Rt Rn Rt encode-width 2 + opcode ordered-memory ;

:: ordered-memory-small ( Wt Rn size opcode -- )
    Wt check-32-bit Rn size opcode ordered-memory ;

ERROR: exclusive-register-overlap status data base ;
:: exclusive-store ( Ws Rt Rn size release -- )
    ! Overlap of status with data, or a non-SP base, is constrained
    ! unpredictable. Match Clang's rejection, including WZR/XZR overlap.
    Ws W/ZR :> status
    Rt R/ZR :> data
    Rn X/SP :> base
    status data = status base = base 31 = not and or
    [ Ws Rt Rn exclusive-register-overlap ] when
    status data base size release {
        { 0b001000 24 }
        { 0b11111 10 }
        16 0 5 30 15
    } encode ;

:: exclusive-store-word ( Ws Rt Rn release -- )
    Ws Rt Rn Rt encode-width 2 + release exclusive-store ;

:: exclusive-store-small ( Ws Wt Rn size release -- )
    Ws Wt check-32-bit Rn size release exclusive-store ;
PRIVATE>

: LDAR   ( Rt Rn -- ) 0b11011111111111 ordered-memory-word ;
: STLR   ( Rt Rn -- ) 0b10011111111111 ordered-memory-word ;
: LDXR   ( Rt Rn -- ) 0b01011111011111 ordered-memory-word ;
: LDAXR  ( Rt Rn -- ) 0b01011111111111 ordered-memory-word ;
: LDARB  ( Wt Rn -- ) 0 0b11011111111111 ordered-memory-small ;
: LDARH  ( Wt Rn -- ) 1 0b11011111111111 ordered-memory-small ;
: STLRB  ( Wt Rn -- ) 0 0b10011111111111 ordered-memory-small ;
: STLRH  ( Wt Rn -- ) 1 0b10011111111111 ordered-memory-small ;
: LDXRB  ( Wt Rn -- ) 0 0b01011111011111 ordered-memory-small ;
: LDXRH  ( Wt Rn -- ) 1 0b01011111011111 ordered-memory-small ;
: LDAXRB ( Wt Rn -- ) 0 0b01011111111111 ordered-memory-small ;
: LDAXRH ( Wt Rn -- ) 1 0b01011111111111 ordered-memory-small ;
: STXR   ( Ws Rt Rn -- ) 0 exclusive-store-word ;
: STLXR  ( Ws Rt Rn -- ) 1 exclusive-store-word ;
: STXRB  ( Ws Wt Rn -- ) 0 0 exclusive-store-small ;
: STXRH  ( Ws Wt Rn -- ) 1 0 exclusive-store-small ;
: STLXRB ( Ws Wt Rn -- ) 0 1 exclusive-store-small ;
: STLXRH ( Ws Wt Rn -- ) 1 1 exclusive-store-small ;

! DMB/DSB accept the architectural four-bit immediate option. ISB and CLREX
! expose the ordinary full-system/default forms, with option 15.
: DMB ( option -- )
    4 check-unsigned-immediate { { 0xd50330bf 0 } 8 } encode ;
: DSB ( option -- )
    4 check-unsigned-immediate { { 0xd503309f 0 } 8 } encode ;
: ISB ( -- ) { { 0xd5033fdf 0 } } encode ;
: CLREX ( -- ) { { 0xd5033f5f 0 } } encode ;

<PRIVATE
: fp-data-processing-3-sources ( Rd Rn Rm Ra negate subtract -- )
    [ 4encode-width*** ] 2dip {
        { 0b11111 24 }
        { F 0 } { F 5 } { F 16 } { F 10 }
        22 21 15
    } encode ;
PRIVATE>

! Fused operations round once; selecting them for a separate multiply/add
! would change numerical semantics, so they are assembler-only for now.
: FMADDs  ( Rd Rn Rm Ra -- ) 0 0 fp-data-processing-3-sources ;
: FMSUBs  ( Rd Rn Rm Ra -- ) 0 1 fp-data-processing-3-sources ;
: FNMADDs ( Rd Rn Rm Ra -- ) 1 0 fp-data-processing-3-sources ;
: FNMSUBs ( Rd Rn Rm Ra -- ) 1 1 fp-data-processing-3-sources ;
