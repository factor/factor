! Copyright (C) 2025 Giftpflanze.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien alien.arrays alien.c-types alien.data arrays assocs
byte-arrays classes.algebra classes.struct combinators
combinators.short-circuit compiler.cfg
compiler.cfg.builder.alien.boxing compiler.cfg.comparisons
compiler.cfg.instructions compiler.cfg.intrinsics
compiler.cfg.parallel-copy compiler.cfg.registers compiler.cfg.stack-frame
compiler.codegen.gc-maps compiler.codegen.labels
compiler.codegen.relocation compiler.constants cpu.architecture
cpu.arm.64.abi cpu.arm.64.assembler cpu.arm.64.assembler.registers
generalizations grouping kernel layouts literals locals make math
math.bitwise math.functions math.order memory namespaces sequences sequences.repeating system ;
FROM: cpu.arm.64.assembler => B ;
IN: cpu.arm.64

ERROR: not-implemented ;

ERROR: %copy-not-implemented dst src rep ;

M: arm.64 machine-registers
    {
        { int-regs ${
            X0  X1  X2  X3  X4  X5  X6  X7  X8
            X10 X11 X12 X13 X14 X17 X23
        } }
        { float-regs ${
            V0  V1  V2  V3  V4  V5  V6  V7
            V16 V17 V18 V19 V20 V21 V22 V23
            V24 V25 V26 V27 V28 V29
        } }
    } ;

M: arm.64 frame-reg FP ;

M: arm.64 gc-root-offset n>> spill-offset 16 + 8 /i ;

: imm>halfwords ( uimm64 -- assoc )
    4 <iota> [
        [ -16 * shift 16 bits ] keep
    ] with map>alist ;

: %load-immediate-movz ( DST assoc -- )
    [ 0 = ] reject-keys [ 0 0 MOVZ ] [
        unclip overd
        first2 MOVZ
        [ first2 MOVK ] with each
    ] if-empty ;

: %load-immediate-movn ( DST assoc -- )
    [ 0xffff = ] reject-keys [ 0 0 MOVN ] [
        unclip overd
        first2 [ bitnot 16 bits ] dip MOVN
        [ first2 MOVK ] with each
    ] if-empty ;

: (%load-immediate-multi) ( DST src -- )
    imm>halfwords
    dup keys [ [ 0 = ] count ] [ [ 0xffff = ] count ] bi >=
    [ %load-immediate-movz ] [ %load-immediate-movn ] if ;

: (%load-immediate) ( DST src -- )
    dup 0 0xffff between? [
        0 MOVZ
    ] [
        dup -0x10000 -1 between? [
            bitnot 16 bits 0 MOVN
        ] [
            (%load-immediate-multi)
        ] if
    ] if ;

M: arm.64 %load-immediate
    dup 0 0xffff between? [
        0 MOVZ
    ] [
        dup -0x10000 -1 between? [
            bitnot 16 bits 0 MOVN
        ] [
            dup logical-64-bit-immediate?
            [ MOVbi ] [ (%load-immediate-multi) ] if
        ] if
    ] if ;

: use-reference-pool? ( -- ? )
    reference-literal-table get [ literal-pool-within-range? ] [ f ] if ; inline

: use-dlsym-pool? ( -- ? )
    dlsym-literal-table get [ literal-pool-within-range? ] [ f ] if ; inline

: %load-reference-pool ( DST obj -- )
    use-reference-pool? [
        [ 0 LDR ] [ rc-relative-arm-b.cond/ldr rel-reference-literal ] bi*
    ] [
        swap (LDR=) rel-literal
    ] if ;

M: arm.64 %load-reference
    {
        { [ dup t eq? ] [ drop VM vm-canonical-true-offset [+] LDR ] }
        { [ dup ] [ %load-reference-pool ] }
        [ drop \ f type-number MOV ]
    } cond ;

:: (%load-binary-inline) ( reg bytes -- )
    <label> :> data
    <label> :> done
    reg 0 LDR data rc-relative-arm-b.cond/ldr label-fixup
    done %jump-label
    bytes length align-code data resolve-label bytes %
    4 align-code done resolve-label ;

:: (%load-binary-literal) ( reg bytes -- )
    literal-pool-within-range? [
        reg 0 LDR
        bytes rc-relative-arm-b.cond/ldr rel-binary-literal
    ] [
        reg bytes (%load-binary-inline)
    ] if ;

M: arm.64 %load-float
    dup float>bits 0 = [
        drop >S WZR FMOV
    ] [
        [ >S ] [ alien.c-types:float <ref> ] bi* (%load-binary-literal)
    ] if ;

M: arm.64 %load-double
    dup double>bits 0 = [
        drop >D XZR FMOV
    ] [
        [ >D ] [ double <ref> ] bi* (%load-binary-literal)
    ] if ;

M: arm.64 %load-vector
    drop [ >Q ] dip (%load-binary-literal) ;

:: extend-offset-with ( reg imm scratch -- operand )
    imm 9 >signed imm =
    [ reg imm [+] ] [ scratch imm (%load-immediate) reg scratch [+] ] if ;

: extend-offset ( reg imm -- operand ) temp extend-offset-with ;

: access-size ( type -- n )
    dup representation? [ rep-size ] [ heap-size ] if ;

:: memory-offset-immediate? ( imm type -- ? )
    type access-size :> size
    imm 9 >signed imm = :> unscaled?
    imm 0 >= imm size mod zero? and
    imm size /i dup 12 bits = and
    unscaled? or ;

:: memory-offset ( reg imm type scratch -- operand )
    imm type memory-offset-immediate?
    [ reg imm [+] ] [ reg imm scratch extend-offset-with ] if ;

: signed-add/sub-immediate? ( n -- ? )
    dup integer? [
        dup 0 < [ neg ] when add/sub-immediate?
    ] [ drop f ] if ;

:: %add-offset ( DST SRC offset -- )
    {
        { [ offset add/sub-immediate? ] [ DST SRC offset ADD ] }
        { [ offset 0 < offset neg add/sub-immediate? and ] [ DST SRC offset neg SUB ] }
        [ temp offset (%load-immediate) DST SRC temp ADD ]
    } cond ;

:: %sub-offset ( DST SRC offset -- )
    {
        { [ offset add/sub-immediate? ] [ DST SRC offset SUB ] }
        { [ offset 0 < offset neg add/sub-immediate? and ] [ DST SRC offset neg ADD ] }
        [ temp offset (%load-immediate) DST SRC temp SUB ]
    } cond ;

: loc>operand ( loc -- operand )
    [ ds-loc? DS RS ? ] [ n>> cells neg extend-offset ] bi ;

M: arm.64 %peek loc>operand LDR ;
M: arm.64 %replace loc>operand STR ;

M: arm.64 %replace-imm
    {
        { [ over 0 = ] [
            nip XZR
            swap
        ] }
        { [ over fixnum? ] [
            [
                [ temp2 ] dip tag-fixnum MOV
                temp2
            ] dip
        ] }
        { [ swap not ] [
            temp2 \ f type-number MOV
            [ temp2 ] dip
        ] }
    } cond %replace ;

: load-clear-value ( -- ) temp2 297 tag-fixnum MOV ;

M: arm.64 %clear load-clear-value temp2 swap %replace ;

! Slots grow down from DS or RS. STP takes the lower address and
! a signed seven-bit offset in cells. Keep the original store order.
:: clear-pair? ( a b -- ? )
    a ds-loc? b ds-loc? =
    a n>> b n>> 1 + = and
    a n>> neg -64 63 between? and ;

M:: arm.64 %clear-slots ( locs -- )
    locs empty? [ load-clear-value ] unless
    0 :> i!
    [ i locs length < ] [
        i locs nth :> loc
        i 1 + locs length < [
            loc i 1 + locs nth clear-pair?
        ] [ f ] if [
            temp2 temp2 loc ds-loc? DS RS ? loc n>> cells neg [+] STP
            i 2 + i!
        ] [
            temp2 loc %replace
            i 1 + i!
        ] if
    ] while ;

M: arm.64 %inc
    [ ds-loc? DS RS ? dup ] [ n>> cells ] bi
    dup 0 > [ %add-offset ] [ neg %sub-offset ] if ;

M: arm.64 stack-frame-size (stack-frame-size) 16 + 16 align ;

M: arm.64 %call 0 BL rc-relative-arm-b rel-word-pic ;

M: arm.64 %jump
    PIC-TAIL 2 insns ADR
    0 B rc-relative-arm-b rel-word-pic-tail ;

M: arm.64 %jump-label 0 B rc-relative-arm-b label-fixup ;

M: arm.64 %return RET ;

M:: arm.64 %dispatch ( SRC TEMP -- )
    temp 3 insns ADR
    temp dup SRC [+] LDR
    temp BR ;

:: (%slot-operand) ( OBJ SLOT scale tag -- operand )
    tag 0 = [
        OBJ SLOT scale <LSL*> [+]
    ] [
        temp OBJ tag %sub-offset
        temp SLOT scale <LSL*> [+]
    ] if ;

M: arm.64 %slot (%slot-operand) LDR ;
M: arm.64 %slot-imm slot-offset extend-offset LDR ;
M: arm.64 %set-slot (%slot-operand) STR ;
M: arm.64 %set-slot-imm slot-offset extend-offset STR ;

M: arm.64 %add ADD ;
M: arm.64 %add-imm dup 0 < [ neg SUB ] [ ADD ] if ;
M: arm.64 %sub SUB ;
M: arm.64 %sub-imm dup 0 < [ neg ADD ] [ SUB ] if ;
M: arm.64 %mul MUL ;
M: arm.64 %mneg MNEG ;

M:: arm.64 %mul-imm ( DST SRC1 src2 -- )
    {
        { [ src2 2 > src2 1 - power-of-2? and ] [
            DST SRC1 SRC1 src2 1 - log2 <LSL> ADD
        ] }
        { [ src2 0 < src2 neg power-of-2? and ] [
            DST SRC1 src2 neg log2 <LSL> NEG
        ] }
        [
            temp src2 (%load-immediate)
            DST SRC1 temp MUL
        ]
    } cond ;

M: arm.64 %and AND ;
M: arm.64 %and-imm AND ;
M: arm.64 %or ORR ;
M: arm.64 %or-imm ORR ;
M: arm.64 %xor EOR ;
M: arm.64 %xor-imm EOR ;
M: arm.64 %shl LSL ;
M: arm.64 %shl-imm LSL ;
M: arm.64 %shr LSR ;
M: arm.64 %shr-imm LSR ;
M: arm.64 %sar ASR ;
M: arm.64 %sar-imm ASR ;

M:: arm.64 %min ( DST SRC1 SRC2 -- )
    SRC1 SRC2 CMP
    DST SRC1 SRC2 LE CSEL ;

M:: arm.64 %max ( DST SRC1 SRC2 -- )
    SRC1 SRC2 CMP
    DST SRC1 SRC2 GE CSEL ;

M: arm.64 %not MVN ;
M: arm.64 %neg NEG ;

M:: arm.64 %log2 ( DST SRC -- )
    DST SRC CLZ
    DST DST 63 EOR ;

M:: arm.64 %bit-count ( DST SRC -- )
    fp-temp >D SRC FMOV
    fp-temp dup 16B CNTv
    fp-temp dup 16B ADDV
    DST fp-temp >D FMOV ;

:: (%boolean) ( DST TEMP -- )
    DST \ f type-number MOV
    TEMP VM vm-canonical-true-offset [+] LDR ;

:: %boolean ( DST cc TEMP -- )
    DST TEMP (%boolean)
    DST TEMP DST cc CSEL ;

M: arm.64 %bit-test
    [ dup integer? [ 2^ ] [
        [ temp ] 2dip LSR
        temp 1
    ] if TST NE ] dip %boolean ;

:: stack@ ( n rep -- operand )
    SP n rep rep reg-class-of int-regs = temp2 temp ? memory-offset ;

:: spill@ ( n rep -- operand )
    n spill-offset :> offset
    SP offset rep rep reg-class-of int-regs = temp2 temp ? memory-offset ;

:: ?spill-slot ( obj rep -- obj' )
    obj spill-slot? [ obj n>> rep spill@ ] [ obj ] if ;

UNION: integer-rep int-rep tagged-rep ;

M:: arm.64 %copy ( dst src rep -- )
    dst rep ?spill-slot
    src rep ?spill-slot
    rep {
        { [ 2over eq? ] [ 3drop ] }
        { [
            3dup
            [ [ register? ] both? ]
            [ integer-rep? ] bi* and
        ] [ drop MOV ] }
        { [
            3dup
            [ offset? ]
            [ register? ]
            [ integer-rep? ] tri* and and
        ] [ drop swap STR ] }
        { [
            3dup
            [ register? ]
            [ offset? ]
            [ integer-rep? ] tri* and and
        ] [ drop LDR ] }
        { [
            3dup
            [ [ register? ] both? ]
            [ double-rep? ] bi* and
        ] [ drop [ >D ] bi@ FMOV ] }
        { [
            3dup
            [ offset? ]
            [ register? ]
            [ double-rep? ] tri* and and
        ] [ drop >D swap STR ] }
        { [
            3dup
            [ register? ]
            [ offset? ]
            [ double-rep? ] tri* and and
        ] [ drop [ >D ] dip LDR ] }
        { [
            3dup
            [ [ register? ] both? ]
            [ float-rep? ] bi* and
        ] [ drop [ >S ] bi@ FMOV ] }
        { [
            3dup
            [ offset? ]
            [ register? ]
            [ float-rep? ] tri* and and
        ] [ drop >S swap STR ] }
        { [
            3dup
            [ register? ]
            [ offset? ]
            [ float-rep? ] tri* and and
        ] [ drop [ >S ] dip LDR ] }
        { [
            3dup
            [ [ register? ] both? ]
            [ small-float-rep? ] bi* and
        ] [ drop [ >S ] bi@ FMOV ] }
        { [
            3dup
            [ offset? ] [ register? ] [ small-float-rep? ] tri* and and
        ] [ drop >H swap STR ] }
        { [
            3dup
            [ register? ] [ offset? ] [ small-float-rep? ] tri* and and
        ] [ drop [ >H ] dip LDR ] }
        { [
            3dup
            [ [ register? ] both? ]
            [ vector-rep? ] bi* and
        ] [ drop 16B MOVv ] }
        { [
            3dup
            [ offset? ]
            [ register? ]
            [ vector-rep? ] tri* and and
        ] [ drop >Q swap STR ] }
        { [
            3dup
            [ register? ]
            [ offset? ]
            [ vector-rep? ] tri* and and
        ] [ drop [ >Q ] dip LDR ] }
        [ %copy-not-implemented ]
    } cond ;

: fixnum-overflow ( label DST SRC1 SRC2 cc quot -- )
    dip {
        { cc-o [ BVS ] }
        { cc/o [ BVC ] }
    } case ; inline

M: arm.64 %fixnum-add [ ADDS ] fixnum-overflow ;
M: arm.64 %fixnum-sub [ SUBS ] fixnum-overflow ;

M:: arm.64 %fixnum-mul ( label DST SRC1 SRC2 cc -- )
    temp SRC1 SRC2 SMULH
    DST SRC1 SRC2 MUL
    temp DST 63 <ASR> CMP
    label cc {
        { cc-o [ BNE ] }
        { cc/o [ BEQ ] }
    } case ;

M: arm.64 %add-float [ >D ] tri@ FADDs ;
M: arm.64 %sub-float [ >D ] tri@ FSUBs ;
M: arm.64 %mul-float [ >D ] tri@ FMULs ;
M: arm.64 %div-float [ >D ] tri@ FDIVs ;
M:: arm.64 %min-float ( DST SRC1 SRC2 -- )
    SRC1 >D SRC2 >D FCMP
    DST >D SRC1 >D SRC2 >D MI FCSEL ;

M:: arm.64 %max-float ( DST SRC1 SRC2 -- )
    SRC1 >D SRC2 >D FCMP
    DST >D SRC1 >D SRC2 >D GT FCSEL ;
M: arm.64 %sqrt [ >D ] bi@ FSQRTs ;
M: arm.64 %abs-float [ >D ] bi@ FABSs ;
M:: arm.64 %float-sign-bit ( DST SRC -- )
    DST SRC >D FMOV
    DST DST 63 LSR ;

M: arm.64 %single>double-float [ >D ] [ >S ] bi* FCVT ;
M: arm.64 %double>single-float [ >S ] [ >D ] bi* FCVT ;

M: arm.64 %integer>float [ >D ] dip SCVTFsi ;
M: arm.64 %float>integer >D FCVTZSsi ;

M: arm.64 has-float>fixnum? t ;
M:: arm.64 %float>fixnum ( DST SRC TEMP -- )
    DST SRC >D FCVTZSsi
    TEMP most-positive-fixnum %load-immediate
    DST TEMP CMP
    DST TEMP DST GT CSEL
    TEMP most-negative-fixnum %load-immediate
    DST TEMP CMP
    DST TEMP DST LT CSEL ;

M: arm.64 %zero-vector drop dup dup 16B EORv ;
M: arm.64 %fill-vector drop dup dup 16B ORNv ;

M:: arm.64 %gather-vector-2 ( DST SRC1 SRC2 rep -- )
    DST 0 D[] SRC1 0 D[] INS
    DST 1 D[] SRC2 0 D[] INS ;

M:: arm.64 %gather-int-vector-2 ( DST SRC1 SRC2 rep -- )
    DST 0 D[] SRC1 INS
    DST 1 D[] SRC2 INS ;

M:: arm.64 %gather-vector-4 ( DST SRC1 SRC2 SRC3 SRC4 rep -- )
    DST 0 S[] SRC1 0 S[] INS
    DST 1 S[] SRC2 0 S[] INS
    DST 2 S[] SRC3 0 S[] INS
    DST 3 S[] SRC4 0 S[] INS ;

M:: arm.64 %gather-int-vector-4 ( DST SRC1 SRC2 SRC3 SRC4 rep -- )
    DST 0 S[] SRC1 INS
    DST 1 S[] SRC2 INS
    DST 2 S[] SRC3 INS
    DST 3 S[] SRC4 INS ;

: >size ( rep -- size ) rep-component-type heap-size log2 ;

: rep-bit-width ( rep -- bits ) rep-component-type heap-size 8 * ;

M: arm.64 %select-vector
    [ >size <vector-element> ] keep
    { char-16-rep short-8-rep int-4-rep } member?
    [ SMOV ] [ UMOV ] if ;

M:: arm.64 %shuffle-vector ( DST SRC INDEX rep -- )
    ! Factor byte shuffles wrap indices, whereas TBL zeroes out-of-range lanes.
    temp 15 MOV
    fp-temp2 temp 16B DUP
    fp-temp2 INDEX fp-temp2 16B ANDv
    DST SRC fp-temp2 TBL ;

M:: arm.64 %shuffle-vector-imm ( DST SRC shuffle rep -- )
    rep rep-component-type heap-size :> bytes
    shuffle [ rep rep-length 1 - bitand bytes * bytes <iota> [ + ] with map ] map concat
    fp-temp swap rep %load-vector
    DST SRC fp-temp TBL ;

M:: arm.64 %shuffle2-vector-imm ( DST SRC1 SRC2 shuffle rep -- )
    rep rep-length :> lanes
    shuffle lanes head-slice [| index i |
        index lanes 2 * 1 - bitand :> lane
        fp-temp i rep >size <vector-element>
        lane lanes < SRC1 SRC2 ? lane lanes mod rep >size <vector-element> INS
    ] each-index
    DST fp-temp 16B MOVv ;

M: arm.64 %shuffle2-vector-imm-reps vector-reps ;

M:: arm.64 %shuffle-vector-halves-imm ( DST SRC1 SRC2 shuffle rep -- )
    rep rep-length 2 /i :> half
    shuffle [| lane i |
        fp-temp i rep >size <vector-element>
        i half < SRC1 SRC2 ? lane rep rep-length 1 - bitand
        rep >size <vector-element> INS
    ] each-index
    DST fp-temp 16B MOVv ;

: >shape ( rep -- shape ) >size 1 <vector-shape> ;

: signed/unsigned ( rep s-op u-op -- )
    [ [ >shape ] [ signed-int-vector-rep? ] bi ] 2dip if ; inline

: signed/unsigned/float ( rep s-op u-op f-op -- )
    reach int-vector-rep?
    [ drop signed/unsigned ]
    [ 2nip [ >shape ] dip call ] if ; inline

: integer/float ( Rd Rn Rm rep int-op fp-op -- )
    [ [ >shape ] [ int-vector-rep? ] bi ] 2dip if ; inline

M: arm.64 %tail>head-vector drop dupd 2D TRN2 ;
M: arm.64 %merge-vector-head >shape ZIP1 ;
M: arm.64 %merge-vector-tail >shape ZIP2 ;
M: arm.64 %float-pack-vector >shape FCVTN ;

M: arm.64 %signed-pack-vector
    ! The representation describes both input and narrowed output signedness.
    [ >size 1 - 1 <vector-shape> ] [ signed-int-vector-rep? ] bi
    [ [ nip SQXTN ] 4keep nipd SQXTN2 ]
    [ [ nip UQXTN ] 4keep nipd UQXTN2 ] if ;

M: arm.64 %unsigned-pack-vector >size 1 - 1 <vector-shape> [ nip UQXTN ] 4keep nipd UQXTN2 ;
M: arm.64 %unpack-vector-head [ SXTL ] [ UXTL ] [ FCVTL ] signed/unsigned/float ;
M: arm.64 %unpack-vector-tail [ SXTL2 ] [ UXTL2 ] [ FCVTL2 ] signed/unsigned/float ;
M: arm.64 %integer>float-vector [ SCVTFvi ] [ UCVTFvi ] signed/unsigned ;
M:: arm.64 %float>integer-vector ( DST SRC rep -- )
    ! Binary32 conversion truncates and wraps modulo 2^32. FCVTZS would
    ! saturate. Recover the integer from the significand and exponent instead.
    ! Keep sign+exponent together: the sign contributes 256 to the shift count,
    ! which USHL ignores. After subtracting 150, nonnegative-source counts are
    ! -150..105 and negative-source counts are 106..361. The wrapped low-byte
    ! counts outside -31..31 all give zero, including subnormals and NaN/inf.
    rep drop
    fp-temp SRC 23 4S USHR
    DST SRC 9 4S SHL
    DST DST 9 4S USHR
    temp 0x800000 (%load-immediate)
    fp-temp2 temp 4S DUP
    DST DST fp-temp2 16B ORRv
    temp 150 MOV
    fp-temp2 temp 4S DUP
    fp-temp fp-temp fp-temp2 4S SUBv
    DST DST fp-temp 4S USHL
    temp 106 MOV
    fp-temp2 temp 4S DUP
    fp-temp fp-temp fp-temp2 4S CMGE
    DST DST fp-temp 16B EORv
    DST DST fp-temp 4S SUBv ;

M: arm.64 %compare-vector
    {
        { cc/<>= [ [| DST SRC1 SRC2 rep |
            fp-temp SRC1 SRC1 rep >shape FCMEQ
            fp-temp2 SRC2 SRC2 rep >shape FCMEQ
            DST fp-temp fp-temp2 16B ANDv
            DST DST 16B MVNv
        ] call ] }
        { cc=  [ [ CMEQ ] [ FCMEQ ] integer/float ] }
        { cc>  [ [ CMGT ] [ CMHI ] [ FCMGT ] signed/unsigned/float ] }
        { cc>= [ [ CMGE ] [ CMHS ] [ FCMGE ] signed/unsigned/float ] }
    } case ;

: %move-float-vector-mask ( DST SRC -- )
    [ fp-temp ] dip 4S CMLT
    fp-temp2 B{
        0x01 0x00 0x00 0x00 0x02 0x00 0x00 0x00
        0x04 0x00 0x00 0x00 0x08 0x00 0x00 0x00
    } f %load-vector
    fp-temp dup fp-temp2 4S ANDv
    fp-temp dup 4S ADDV
    >W fp-temp >S FMOV ;

: %move-int-vector-mask ( DST SRC -- )
    [ fp-temp ] dip 16B CMLT
    fp-temp2 B{
        0x01 0x02 0x04 0x08 0x10 0x20 0x40 0x80
        0x01 0x02 0x04 0x08 0x10 0x20 0x40 0x80
    } f %load-vector
    fp-temp dup fp-temp2 16B ANDv
    fp-temp2 fp-temp 16B UXTL
    fp-temp dup 16B SHLL2
    fp-temp dup fp-temp2 8H ADDP
    fp-temp dup 8H ADDV
    >W fp-temp >S FMOV ;

M: arm.64 %move-vector-mask
    float-vector-rep? [ %move-float-vector-mask ] [ %move-int-vector-mask ] if ;

: vector-test-condition ( vcc -- condition )
    {
        { vcc-any    [ LT ] }
        { vcc-none   [ GE ] }
        { vcc-all    [ LT ] }
        { vcc-notall [ GE ] }
    } case ;

:: prepare-vector-test ( SRC TEMP rep vcc -- condition )
    rep float-vector-rep? [
        fp-temp SRC 4S vcc { vcc-all vcc-notall } member-eq? [ SMAXV ] [ SMINV ] if
        TEMP >W fp-temp >S FMOV
    ] [
        fp-temp SRC 16B vcc { vcc-all vcc-notall } member-eq? [ SMAXV ] [ SMINV ] if
        TEMP >W fp-temp 0 B[] SMOV
    ] if
    TEMP >W WZR CMP
    vcc vector-test-condition ;

M:: arm.64 %test-vector ( DST SRC TEMP rep vcc -- )
    SRC TEMP rep vcc prepare-vector-test :> condition
    DST condition TEMP %boolean ;

M:: arm.64 %test-vector-branch ( label SRC TEMP rep vcc -- )
    SRC TEMP rep vcc prepare-vector-test :> condition
    label condition B.cond ;

M: arm.64 %add-vector [ ADDv ] [ FADDv ] integer/float ;
M: arm.64 %saturated-add-vector [ SQADD ] [ UQADD ] signed/unsigned ;
M: arm.64 %add-sub-vector 4drop not-implemented ;
M: arm.64 %sub-vector [ SUBv ] [ FSUBv ] integer/float ;
M: arm.64 %saturated-sub-vector [ SQSUB ] [ UQSUB ] signed/unsigned ;
M:: arm.64 %mul-vector ( DST SRC1 SRC2 rep -- )
    rep { longlong-2-rep ulonglong-2-rep } member? [
        2 <iota> [| i |
            temp SRC1 i D[] UMOV
            temp2 SRC2 i D[] UMOV
            temp temp temp2 MUL
            fp-temp i D[] temp INS
        ] each
        DST fp-temp 16B MOVv
    ] [ DST SRC1 SRC2 rep [ MULv ] [ FMULv ] integer/float ] if ;

M:: arm.64 %mul-high-vector ( DST SRC1 SRC2 rep -- )
    fp-temp SRC1 SRC2 rep [ SMULL ] [ UMULL ] signed/unsigned
    fp-temp2 SRC1 SRC2 rep [ SMULL2 ] [ UMULL2 ] signed/unsigned
    DST fp-temp fp-temp2 rep >shape UZP2 ;

M:: arm.64 %saturated-mul-vector ( DST SRC1 SRC2 rep -- )
    fp-temp SRC1 SRC2 rep [ SMULL ] [ UMULL ] signed/unsigned
    fp-temp2 SRC1 SRC2 rep [ SMULL2 ] [ UMULL2 ] signed/unsigned
    DST fp-temp rep [ SQXTN ] [ UQXTN ] signed/unsigned
    DST fp-temp2 rep [ SQXTN2 ] [ UQXTN2 ] signed/unsigned ;
M: arm.64 %div-vector >shape FDIVv ;
M:: arm.64 %min-vector ( DST SRC1 SRC2 rep -- )
    rep { longlong-2-rep ulonglong-2-rep } member? [
        fp-temp SRC1 SRC2 rep [ CMGT ] [ CMHI ] signed/unsigned
        fp-temp SRC2 SRC1 16B BSLv
        DST fp-temp 16B MOVv
    ] [ DST SRC1 SRC2 rep [ SMIN ] [ UMIN ] [ FMINNMv ] signed/unsigned/float ] if ;
M:: arm.64 %max-vector ( DST SRC1 SRC2 rep -- )
    rep { longlong-2-rep ulonglong-2-rep } member? [
        fp-temp SRC1 SRC2 rep [ CMGT ] [ CMHI ] signed/unsigned
        fp-temp SRC1 SRC2 16B BSLv
        DST fp-temp 16B MOVv
    ] [ DST SRC1 SRC2 rep [ SMAX ] [ UMAX ] [ FMAXNMv ] signed/unsigned/float ] if ;
M:: arm.64 %avg-vector ( DST SRC1 SRC2 rep -- )
    rep { longlong-2-rep ulonglong-2-rep } member? [
        fp-temp SRC1 SRC2 16B ORRv
        fp-temp2 SRC1 SRC2 16B EORv
        fp-temp2 fp-temp2 1 rep [ SSHR ] [ USHR ] signed/unsigned
        DST fp-temp fp-temp2 2D SUBv
    ] [ DST SRC1 SRC2 rep [ SRHADD ] [ URHADD ] signed/unsigned ] if ;
M:: arm.64 %sad-vector ( DST SRC1 SRC2 rep -- )
    fp-temp SRC1 SRC2 rep [ SABD ] [ UABD ] signed/unsigned
    DST fp-temp rep >shape UADDLV ;
M: arm.64 %sqrt-vector >shape FSQRTv ;
M: arm.64 %horizontal-add-vector [ ADDP ] [ FADDP ] integer/float ;
M: arm.64 %abs-vector [ ABSv ] [ FABSv ] integer/float ;
M: arm.64 %and-vector drop 16B ANDv ;
M: arm.64 %andn-vector drop swap 16B BICv ;
M: arm.64 %or-vector drop 16B ORRv ;
M: arm.64 %xor-vector drop 16B EORv ;
M: arm.64 %not-vector drop 16B MVNv ;

:: %vector-shift-count ( COUNT rep -- )
    temp rep rep-bit-width MOV
    COUNT temp CMP
    temp COUNT temp LO CSEL
    fp-temp temp rep >shape DUP ;

M:: arm.64 %shl-vector-count ( DST SRC COUNT rep -- )
    COUNT rep %vector-shift-count
    DST SRC fp-temp rep >shape USHL ;

M:: arm.64 %shr-vector-count ( DST SRC COUNT rep -- )
    COUNT rep %vector-shift-count
    fp-temp fp-temp rep >shape NEGv
    DST SRC fp-temp rep [ SSHL ] [ USHL ] signed/unsigned ;
M:: arm.64 %shl-vector-imm ( DST SRC1 src2 rep -- )
    src2 rep rep-bit-width >=
    [ DST dup dup 16B EORv ]
    [ DST SRC1 src2 rep >shape SHL ] if ;

M:: arm.64 %shr-vector-imm ( DST SRC1 src2 rep -- )
    src2 0 =
    [ DST SRC1 16B MOVv ] [
        DST SRC1 src2 rep rep-bit-width min rep
        [ SSHR ] [ USHR ] signed/unsigned
    ] if ;

M:: arm.64 %horizontal-shl-vector-imm ( DST SRC1 src2 rep -- )
    src2 0 =
    [ DST SRC1 16B MOVv ] [
        src2 16 >=
        [ DST dup dup 16B EORv ] [
            fp-temp dup dup 16B EORv
            DST fp-temp SRC1 16 src2 - 16B EXT
        ] if
    ] if ;

M:: arm.64 %horizontal-shr-vector-imm ( DST SRC1 src2 rep -- )
    src2 16 >=
    [ DST dup dup 16B EORv ] [
        fp-temp dup dup 16B EORv
        DST SRC1 fp-temp src2 16B EXT
    ] if ;

M: arm.64 %integer>scalar drop [ >D ] dip FMOV ;

M: arm.64 %scalar>integer
    [ 0 ] dip [ rep-size log2 <vector-element> ] keep
    { char-scalar-rep short-scalar-rep int-scalar-rep } member?
    [ SMOV ] [ UMOV ] if ;

M: arm.64 %vector>scalar %copy ;
M: arm.64 %scalar>vector %copy ;

CONSTANT: int-vector-reps
    {
        char-16-rep
        uchar-16-rep
        short-8-rep
        ushort-8-rep
        int-4-rep
        uint-4-rep
        longlong-2-rep
        ulonglong-2-rep
    }

CONSTANT: float-vector-reps
    {
        float-4-rep
        double-2-rep
    }

M: arm.64 %zero-vector-reps vector-reps ;
M: arm.64 %fill-vector-reps vector-reps ;
M: arm.64 %gather-vector-2-reps { double-2-rep longlong-2-rep ulonglong-2-rep } ;
M: arm.64 %gather-int-vector-2-reps { longlong-2-rep ulonglong-2-rep } ;
M: arm.64 %gather-vector-4-reps { float-4-rep int-4-rep uint-4-rep } ;
M: arm.64 %gather-int-vector-4-reps { int-4-rep uint-4-rep } ;
M: arm.64 %select-vector-reps int-vector-reps ;
M: arm.64 %alien-vector-reps vector-reps ;
M: arm.64 %shuffle-vector-reps vector-reps ;
M: arm.64 %shuffle-vector-imm-reps vector-reps ;
M: arm.64 %shuffle-vector-halves-imm-reps { float-4-rep double-2-rep } ;
M: arm.64 %merge-vector-reps vector-reps ;
M: arm.64 %float-pack-vector-reps { double-2-rep } ;
M: arm.64 %signed-pack-vector-reps { short-8-rep ushort-8-rep int-4-rep uint-4-rep longlong-2-rep ulonglong-2-rep } ;
M: arm.64 %unsigned-pack-vector-reps { ushort-8-rep uint-4-rep ulonglong-2-rep } ;
M: arm.64 %unpack-vector-head-reps { float-4-rep char-16-rep uchar-16-rep short-8-rep ushort-8-rep int-4-rep uint-4-rep } ;
M: arm.64 %unpack-vector-tail-reps { float-4-rep char-16-rep uchar-16-rep short-8-rep ushort-8-rep int-4-rep uint-4-rep } ;
M: arm.64 %integer>float-vector-reps { int-4-rep uint-4-rep longlong-2-rep ulonglong-2-rep } ;
! Binary64 still uses the portable truncation/modulo conversion.
M: arm.64 %float>integer-vector-reps { float-4-rep } ;
M: arm.64 %compare-vector-reps
    dup cc/<>= eq? [ drop float-vector-reps ]
    [ { cc< cc<= cc> cc>= cc= cc<> } member? baseline-vector-reps and ] if ;

M: arm.64 %compare-vector-ccs
    nip {
        { cc/<>= [ { { cc/<>= f } } f ] }
        { cc<  [ { { cc>  t } } f ] }
        { cc<= [ { { cc>= t } } f ] }
        { cc>  [ { { cc>  f } } f ] }
        { cc>= [ { { cc>= f } } f ] }
        { cc=  [ { { cc=  f } } f ] }
        { cc<> [ { { cc=  f } } t ] }
    } case ;

M: arm.64 %move-vector-mask-reps vector-reps ;
M: arm.64 %test-vector-reps vector-reps ;
M: arm.64 %add-vector-reps baseline-vector-reps ;
M: arm.64 %saturated-add-vector-reps int-vector-reps ;
M: arm.64 %sub-vector-reps baseline-vector-reps ;
M: arm.64 %saturated-sub-vector-reps int-vector-reps ;
M: arm.64 %mul-vector-reps baseline-vector-reps ;
M: arm.64 %mul-high-vector-reps { char-16-rep uchar-16-rep short-8-rep ushort-8-rep int-4-rep uint-4-rep } ;
M: arm.64 %saturated-mul-vector-reps { char-16-rep uchar-16-rep short-8-rep ushort-8-rep int-4-rep uint-4-rep } ;
M: arm.64 %mul-horizontal-add-vector-reps f ;
M: arm.64 %div-vector-reps float-vector-reps ;
M: arm.64 %min-vector-reps baseline-vector-reps ;
M: arm.64 %max-vector-reps baseline-vector-reps ;
M: arm.64 %avg-vector-reps int-vector-reps ;
M: arm.64 %sad-vector-reps { char-16-rep uchar-16-rep short-8-rep ushort-8-rep int-4-rep uint-4-rep } ;
M: arm.64 %sqrt-vector-reps float-vector-reps ;
M: arm.64 %horizontal-add-vector-reps baseline-vector-reps ;
M: arm.64 %abs-vector-reps baseline-vector-reps ;
M: arm.64 %and-vector-reps int-vector-reps ;
M: arm.64 %andn-vector-reps int-vector-reps ;
M: arm.64 %or-vector-reps int-vector-reps ;
M: arm.64 %xor-vector-reps int-vector-reps ;
M: arm.64 %not-vector-reps int-vector-reps ;
M: arm.64 %shl-vector-count-reps int-vector-reps ;
M: arm.64 %shr-vector-count-reps int-vector-reps ;
M: arm.64 %shl-vector-imm-reps int-vector-reps ;
M: arm.64 %shr-vector-imm-reps int-vector-reps ;
M: arm.64 %horizontal-shl-vector-imm-reps vector-reps ;
M: arm.64 %horizontal-shr-vector-imm-reps vector-reps ;

M: arm.64 %unbox-alien alien-offset [+] LDR ;

M:: arm.64 %unbox-any-c-ptr ( DST SRC -- )
    <label> :> end
    DST XZR MOV
    SRC \ f type-number CMP
    end BEQ
    DST SRC tag-mask get AND
    DST alien type-number CMP
    DST SRC byte-array-offset ADD
    end BNE
    DST SRC alien-offset [+] LDR
    end resolve-label ;

: alien@ ( reg n -- operand ) cells alien type-number - [+] ;

M:: arm.64 %box-alien ( DST SRC TEMP -- )
    <label> :> end
    DST \ f type-number MOV
    SRC end CBZ
    DST 5 cells alien TEMP %allot
    temp \ f type-number MOV
    temp DST 1 alien@ STR
    temp DST 2 alien@ STR
    SRC  DST 3 alien@ STR
    SRC  DST 4 alien@ STR
    end resolve-label ;

:: %box-displaced-alien/f ( DST DISP -- )
    temp \ f type-number MOV
    temp DST 1 alien@ STR
    DISP DST 3 alien@ STR
    DISP DST 4 alien@ STR ;

:: %box-displaced-alien/alien ( DST DISP BASE TEMP -- )
    temp BASE 1 alien@ LDR
    temp DST  1 alien@ STR
    temp BASE 2 alien@ LDR
    temp DST  2 alien@ STR
    temp BASE 3 alien@ LDR
    temp dup DISP ADD
    temp DST  3 alien@ STR
    temp BASE 4 alien@ LDR
    temp dup DISP ADD
    temp DST  4 alien@ STR ;

:: %box-displaced-alien/byte-array ( DST DISP BASE TEMP -- )
    BASE DST 1 alien@ STR
    DISP DST 3 alien@ STR
    temp BASE DISP ADD
    temp dup byte-array-offset ADD
    temp DST 4 alien@ STR ;

:: %box-displaced-alien/dynamic ( DST DISP BASE TEMP end -- )
    <label> :> not-f
    <label> :> not-alien
    temp BASE tag-mask get AND
    temp \ f type-number CMP
    not-f BNE
    DST DISP %box-displaced-alien/f
    end B
    not-f resolve-label
    temp alien type-number CMP
    not-alien BNE
    DST DISP BASE TEMP %box-displaced-alien/alien
    end B
    not-alien resolve-label
    DST DISP BASE TEMP %box-displaced-alien/byte-array ;

M:: arm.64 %box-displaced-alien ( DST DISP BASE TEMP base-class -- )
    <label> :> end
    DST BASE MOV
    DISP end CBZ
    DST 5 cells alien TEMP %allot
    temp \ f type-number MOV
    temp DST 2 alien@ STR
    DST DISP BASE TEMP {
        { [ base-class \ f class<= ] [ 2drop %box-displaced-alien/f ] }
        { [ base-class \ alien class<= ] [ %box-displaced-alien/alien ] }
        { [ base-class \ byte-array class<= ] [ %box-displaced-alien/byte-array ] }
        [ end %box-displaced-alien/dynamic ]
    } cond
    end resolve-label ;

M: arm.64 %convert-integer
    [ [ 0 ] dip heap-size 8 * ] [ c-type-signed ] bi
    [ SBFX ] [ UBFX ] if ;

:: (%memory) ( BASE DISP scale offset type -- operand )
    type access-size log2 :> sh
    scale 0 = scale sh = or [
        offset 0 = [
            BASE DISP scale <LSL*> [+]
        ] [
            temp BASE offset %add-offset
            temp DISP scale <LSL*> [+]
        ] if
    ] [
        temp BASE DISP scale <LSL> ADD
        offset 0 = [ temp [] ] [ temp offset type temp2 memory-offset ] if
    ] if ;

M: arm.64 %load-memory or* [ (%memory) ] keep LDR* ;
M: arm.64 %load-memory-imm or* [ temp memory-offset ] keep LDR* ;
M: arm.64 %store-memory or* [ (%memory) ] keep STR* ;
M: arm.64 %store-memory-imm or* [ temp memory-offset ] keep STR* ;

M:: arm.64 %alien-global ( DST symbol library -- )
    use-dlsym-pool? [
        DST 0 LDR
        symbol library rc-relative-arm-b.cond/ldr rel-dlsym-literal
    ] [
        DST (LDR=) :> class
        symbol library class rel-dlsym
    ] if ;

M: arm.64 %vm-field [ VM ] dip [+] LDR ;
M: arm.64 %set-vm-field [ VM ] dip [+] STR ;
M: arm.64 %context-field [ CTX ] dip cells [+] LDR ;
M: arm.64 %set-context-field drop [ CTX ] dip cells [+] STR ;

M:: arm.64 %allot ( DST size class TEMP -- )
    DST VM vm-nursery-here-offset [+] LDR
    temp DST size data-alignment get align %add-offset
    temp VM vm-nursery-here-offset [+] STR
    temp class type-number tag-header MOV
    temp DST [] STR
    DST dup class type-number ADD ;

:: (%write-barrier) ( ADDR CARD TEMP -- )
    CARD ADDR card-bits LSR
    TEMP temp2 VM vm-cards-offset-offset [+] LDP
    temp card-mark MOV
    temp TEMP CARD [+] STRB
    CARD dup deck-bits card-bits - LSR
    temp temp2 CARD [+] STRB ;

M:: arm.64 %write-barrier ( SRC SLOT scale tag CARD TEMP -- )
    tag 0 = [
        CARD SRC SLOT scale <LSL> ADD
    ] [
        CARD SRC tag %sub-offset
        CARD dup SLOT scale <LSL> ADD
    ] if
    CARD dup TEMP (%write-barrier) ;

M:: arm.64 %write-barrier-imm ( SRC slot tag CARD TEMP -- )
    slot 0 1 between? [
        SRC CARD TEMP (%write-barrier)
    ] [
        CARD SRC slot tag slot-offset %add-offset
        CARD dup TEMP (%write-barrier)
    ] if ;

M:: arm.64 %check-nursery-branch ( label size cc TEMP1 TEMP2 -- )
    TEMP1 VM vm-nursery-here-offset [+] LDR
    TEMP1 dup size %add-offset
    TEMP2 VM vm-nursery-end-offset [+] LDR
    TEMP1 TEMP2 CMP
    cc {
        { cc<= [ label BLE ] }
        { cc/<= [ label BGT ] }
    } case ;

M: arm.64 %call-gc \ minor-gc %call gc-map-here ;

M: arm.64 %prologue
    FP LR SP -16 [pre] STP
    FP SP MOV
    16 - [ [ SP dup ] dip %sub-offset ] unless-zero ;

M: arm.64 %epilogue
    16 - [ [ SP dup ] dip %add-offset ] unless-zero
    FP LR SP 16 [post] LDP ;

M: arm.64 %safepoint XZR SAFEPOINT [] LDR ;

M: arm.64 safepoint-preserved-reg-classes { int-regs float-regs } ;

: cc>cond ( cc -- cond )
    order-cc {
        ${ cc<  LT }
        ${ cc<= LE }
        ${ cc>  GT }
        ${ cc>= GE }
        ${ cc=  EQ }
        ${ cc/= NE }
    } at ;

: (%cmp-imm) ( SRC1 imm -- )
    dup 0 < [ neg CMN ] [ CMP ] if ; inline

M: arm.64 %compare [ CMP ] [ cc>cond ] [ %boolean ] tri* ;

: (%compare-imm) ( SRC1 src2 -- ) [ tag-fixnum ] [ \ f type-number ] if* (%cmp-imm) ; inline

M: arm.64 %compare-imm [ (%compare-imm) ] [ cc>cond ] [ %boolean ] tri* ;
M: arm.64 %compare-integer-imm [ (%cmp-imm) ] [ cc>cond ] [ %boolean ] tri* ;

: (%test-imm) ( SRC1 src2 -- )
    dup logical-64-bit-immediate? [ TST ] [
        [ temp ] dip (%load-immediate) temp TST
    ] if ; inline

M: arm.64 %test [ TST ] [ cc>cond ] [ %boolean ] tri* ;
M: arm.64 %test-imm [ (%test-imm) ] [ cc>cond ] [ %boolean ] tri* ;

:: %csel-float<> ( DST TEMP -- )
    DST TEMP (%boolean)
    TEMP TEMP DST NE CSEL
    DST TEMP DST VC CSEL ;

:: %csel-float/<> ( DST TEMP -- )
    DST TEMP (%boolean)
    DST TEMP DST EQ CSEL
    DST TEMP DST VS CSEL ;

:: (%compare-float) ( DST cc TEMP -- )
    cc {
        { cc<    [ DST LO TEMP %boolean ] }
        { cc<=   [ DST LS TEMP %boolean ] }
        { cc>    [ DST GT TEMP %boolean ] }
        { cc>=   [ DST GE TEMP %boolean ] }
        { cc=    [ DST EQ TEMP %boolean ] }
        { cc<>   [ DST    TEMP %csel-float<>  ] }
        { cc<>=  [ DST VC TEMP %boolean ] }
        { cc/<   [ DST HS TEMP %boolean ] }
        { cc/<=  [ DST HI TEMP %boolean ] }
        { cc/>   [ DST LE TEMP %boolean ] }
        { cc/>=  [ DST LT TEMP %boolean ] }
        { cc/=   [ DST NE TEMP %boolean ] }
        { cc/<>  [ DST    TEMP %csel-float/<> ] }
        { cc/<>= [ DST VS TEMP %boolean ] }
    } case ;

M: arm.64 %compare-float-ordered [ [ >D ] bi@ FCMPE ] 2dip (%compare-float) ;
M: arm.64 %compare-float-unordered [ [ >D ] bi@ FCMP ] 2dip (%compare-float) ;
M: arm.64 %compare-branch [ CMP ] dip cc>cond B.cond ;

M:: arm.64 %compare-imm-branch ( label SRC1 src2 cc -- )
    src2 0 = cc { cc= cc/= } member-eq? and [
        SRC1 label cc cc= eq? [ CBZ ] [ CBNZ ] if
    ] [
        SRC1 src2 (%compare-imm)
        label cc cc>cond B.cond
    ] if ;

M:: arm.64 %compare-integer-imm-branch ( label SRC1 src2 cc -- )
    src2 0 = cc { cc= cc/= } member-eq? and [
        SRC1 label cc cc= eq? [ CBZ ] [ CBNZ ] if
    ] [
        SRC1 src2 (%cmp-imm)
        label cc cc>cond B.cond
    ] if ;

M:: arm.64 %test-branch ( label SRC1 SRC2 cc -- )
    SRC1 SRC2 eq? cc { cc= cc/= } member-eq? and [
        SRC1 label cc cc= eq? [ CBZ ] [ CBNZ ] if
    ] [
        SRC1 SRC2 TST
        label cc cc>cond B.cond
    ] if ;

M:: arm.64 %test-imm-branch ( label SRC1 src2 cc -- )
    SRC1 src2 (%test-imm)
    label cc cc>cond B.cond ;

: %branch-float<> ( label -- )
    3 insns BEQ
    2 insns BVS
    B ;

: %branch-float/<> ( label -- )
    2 insns BEQ
    2 insns BVC
    B ;

: (%compare-float-branch) ( label cc -- )
    {
        { cc<    [ BLO ] }
        { cc<=   [ BLS ] }
        { cc>    [ BGT ] }
        { cc>=   [ BGE ] }
        { cc=    [ BEQ ] }
        { cc<>   [ %branch-float<> ] }
        { cc<>=  [ BVC ] }
        { cc/<   [ BHS ] }
        { cc/<=  [ BHI ] }
        { cc/>   [ BLE ] }
        { cc/>=  [ BLT ] }
        { cc/=   [ BNE ] }
        { cc/<>  [ %branch-float/<> ] }
        { cc/<>= [ BVS ] }
    } case ;

M: arm.64 %compare-float-ordered-branch [ [ >D ] bi@ FCMPE ] dip (%compare-float-branch) ;
M: arm.64 %compare-float-unordered-branch [ [ >D ] bi@ FCMP ] dip (%compare-float-branch) ;

M: arm.64 %spill -rot %copy ;
M: arm.64 %reload swap %copy ;

M: arm.64 return-regs
    {
        { int-regs ${ X0 X1 } }
        { float-regs ${ V0 V1 V2 V3 } }
    } ;

M: arm.64 param-regs
    drop {
        { int-regs ${ X0 X1 X2 X3 X4 X5 X6 X7 } }
        { float-regs ${ V0 V1 V2 V3 V4 V5 V6 V7 } }
    } ;

M: arm.64 return-struct-in-registers? value-struct? ;

: homogeneous-float/vector-aggregate? ( c-type -- reps ? )
    lookup-c-type homogeneous-aggregate-members
    [ [ third ] map t ] [ { } f ] if* ;

M: arm.64 value-struct?
    windows-arm64-varargs? get [ heap-size 16 <= ] [
        [ heap-size 16 <= ]
        [ homogeneous-float/vector-aggregate? nip ] bi or
    ] if ;

:: mark-struct-reps ( reps -- reps' )
    reps [| rep i |
        rep first3 rep first rep-size 4array
        i 0 = reps length 0 ? suffix
    ] map-index ;

M: arm.64 flatten-struct-type
    windows-arm64-varargs? get [
        call-next-method
    ] [
        dup homogeneous-float/vector-aggregate?
        [ nip [ f f 3array ] map record-reg-reps ]
        [ drop call-next-method ] if mark-struct-reps
    ] if ;

M: arm.64 dummy-stack-params? f ;
M: arm.64 dummy-int-params? f ;
M: arm.64 dummy-fp-params? f ;
M: arm.64 float-right-align-on-stack? f ;
M: arm.64 struct-return-on-stack? f ;
M: arm.64 struct-return-register XR ;

: return-reg ( rep -- reg ) reg-class-of return-regs at first ;

: %load-reg-param ( vreg rep reg -- ) swap %copy ;

: %load-return ( DST rep -- ) dup return-reg %load-reg-param ;

M:: arm.64 %unbox ( DST SRC func rep -- )
    arg1 SRC tagged-rep %copy
    arg2 VM MOV
    func f f %c-invoke
    rep small-float-rep?
    [ fp-temp >S W0 FMOV DST fp-temp rep %copy ]
    [ DST rep %load-return ] if ;

M:: arm.64 %local-allot ( DST size align offset -- )
    DST SP offset local-allot-offset %add-offset ;

M:: arm.64 %box ( DST SRC func rep gc-map -- )
    rep small-float-rep? [
        fp-temp SRC rep %copy
        W0 fp-temp >S FMOV
        W0 W0 0xffff AND
        arg2 VM MOV
    ] [
        rep reg-class-of f param-regs at first SRC rep %copy
        rep int-rep? arg2 arg1 ? VM MOV
    ] if
    func f gc-map %c-invoke
    DST int-rep %load-return ;

M:: arm.64 %save-context ( TEMP1 TEMP2 -- )
    ! On ARM64 every C/runtime call enters through TRAMPOLINE/TRAMPOLINE2,
    ! which stores the call frame FP into ctx->callstack_top.
    DS RS CTX context-datastack-offset [+] STP ;

M:: arm.64 %c-invoke ( symbols dll gc-map -- )
    use-dlsym-pool? [
        IP0 0 LDR
        symbols dll rc-relative-arm-b.cond/ldr rel-dlsym-literal
        TRAMPOLINE BLR
        gc-map gc-map-here
    ] [
        (LDR=BLR*-call)
        gc-map gc-map-here
        symbols dll (LDR=BLR-pool)
    ] if ;

:: %c-invoke-tramp2 ( stack-size symbols dll gc-map -- )
    IP1 SP stack-size 16 - %add-offset
    use-dlsym-pool? [
        IP0 0 LDR
        symbols dll rc-relative-arm-b.cond/ldr rel-dlsym-literal
        TRAMPOLINE2 BLR
        gc-map gc-map-here
    ] [
        (LDR=BLR**-call)
        gc-map gc-map-here
        symbols dll (LDR=BLR-pool)
    ] if ;

M: arm.64 %alien-invoke
    reach [ '[ _ _ _ %c-invoke ] ] [ -roll '[ _ _ _ _ %c-invoke-tramp2 ] ]
    if-zero %alien-assembly ;

: ?spill-slot* ( obj -- obj )
    dup spill-slot? [
        [ temp ] dip n>> int-rep spill@ LDR
        temp
    ] when ;

M: arm.64 %alien-indirect
    [ 8 nrot ] dip pick [ '[
        IP0 _ ?spill-slot* MOV
        TRAMPOLINE BLR
        _ gc-map-here
    ] ] [ -rot '[
        IP1 SP _ 16 - %add-offset
        IP0 _ ?spill-slot* MOV
        TRAMPOLINE2 BLR
        _ gc-map-here
    ] ] if-zero %alien-assembly ;

: %store-reg-param ( vreg rep reg -- ) -rot %copy ;

: %store-reg-param-class ( inputs temp-reg copy-rep -- )
    [ [ [ third ] [ first ] bi 2array ] map [ first2 eq? ] reject ] 2dip
    pick empty? [ 3drop ] [
        [ '[ drop _ ] ] [ '[ _ %copy ] ] bi* parallel-mapping
    ] if ;

: %store-reg-params ( reg-inputs -- )
    [ first register? ] partition [
        [ second reg-class-of int-regs eq? ] partition
        [ temp int-rep %store-reg-param-class ]
        [ fp-temp char-16-rep %store-reg-param-class ] bi*
    ] [
        [ first3 %store-reg-param ] each
    ] bi* ;

: temp-regs ( -- alist )
    {
        { int-regs ${ temp } }
        { float-regs ${ fp-temp } }
    } ;

: temp-reg ( rep -- reg ) reg-class-of temp-regs at first ;

: narrow-stack-type ( rep size -- type )
    {
        { 1 [ drop uchar ] }
        { 2 [ drop ushort ] }
        { 4 [ drop uint ] }
        [ drop ]
    } case ;

:: stack-param@ ( n rep size -- operand )
    SP n rep size narrow-stack-type
    rep reg-class-of int-regs = temp2 temp ? memory-offset ;

: store-stack-narrow ( Xreg operand size -- )
    {
        { 1 [ [ >W ] dip STRB ] }
        { 2 [ [ >W ] dip STRH ] }
        { 4 [ [ >W ] dip STR ] }
        [ drop STR ]
    } case ;

:: %store-stack-param ( vreg rep n size -- )
    rep temp-reg vreg rep %copy
    rep integer-rep?
    [ rep temp-reg n rep size stack-param@ size store-stack-narrow ]
    [ n rep stack@ rep temp-reg rep %copy ] if ;

M: arm.64 %alien-assembly
    3nip swap [ swap ] 2dip {
        [ [ first4 %store-stack-param ] each ]
        [ %store-reg-params ]
        [ call( -- ) ]
        [ [ first3 %load-reg-param ] each ]
    } spread drop ;

:: next-stack-param@ ( n rep size -- operand )
    ! CALLBACK-STUB switches to a Factor stack after saving seven register
    ! pairs on the native stack. Incoming stack arguments remain on that
    ! native stack; Windows additionally saves a pair of TEB stack bounds.
    temp2 CTX context-callstack-save-offset [+] LDR
    temp2 n os windows? 128 112 ? + rep size narrow-stack-type temp memory-offset ;

: next-stack@ ( n rep -- operand )
    dup rep-size next-stack-param@ ;

: load-stack-narrow ( Xreg operand size -- )
    {
        { 1 [ [ >W ] dip LDRB ] }
        { 2 [ [ >W ] dip LDRH ] }
        { 4 [ [ >W ] dip LDR ] }
        [ drop LDR ]
    } case ;

:: %load-stack-param ( vreg rep n size -- )
    rep integer-rep?
    [ rep temp-reg n rep size next-stack-param@ size load-stack-narrow ]
    [ rep temp-reg n rep next-stack@ rep %copy ] if
    vreg rep temp-reg rep %copy ;

M: arm.64 %callback-inputs
    [ [ first3 %load-reg-param ] each ]
    [ [ first4 %load-stack-param ] each ] bi*
    arg1 VM MOV
    arg2 XZR MOV
    "begin_callback" f f %c-invoke ;

M: arm.64 %callback-stack
    dup CTX context-callstack-save-offset [+] LDR
    dup os windows? 320 304 ? ADD ;

M: arm.64 %callback-outputs
    arg1 VM MOV
    "end_callback" f f %c-invoke
    [ first3 %store-reg-param ] each ;

M: arm.64 enable-cpu-features
    enable-alien-4-intrinsics
    enable-float-intrinsics
    enable-fsqrt
    enable-float-abs
    enable-float-sign-bit
    enable-float-min/max
    enable-min/max
    enable-log2
    enable-bit-count
    enable-bit-test ;

M: arm.64 complex-addressing? t ;
M: arm.64 integer-float-needs-stack-frame? f ;
M: arm.64 fused-unboxing? t ;
M: arm.64 test-instruction? t ;

M: arm.64 immediate-arithmetic? signed-add/sub-immediate? ;
M: arm.64 immediate-bitwise? logical-64-bit-immediate? ;
M: arm.64 immediate-comparand?
    dup fixnum? [ tag-fixnum signed-add/sub-immediate? ] [ not ] if ;
M: arm.64 immediate-store?
    {
        { [ dup fixnum? ] [ tag-fixnum 16 unsigned-immediate? ] }
        { [ dup not ] [ drop t ] }
        [ drop f ]
    } cond ;

! Portable SIMD operation families. The operation is a compile-time literal.
: reduction-vector-reps ( -- reps )
    { char-16-rep uchar-16-rep short-8-rep ushort-8-rep int-4-rep uint-4-rep float-4-rep double-2-rep } ;

M: arm.64 %unary-vector-function-reps
    {
        { "min-element" [ reduction-vector-reps ] }
        { "max-element" [ reduction-vector-reps ] }
        { "floor" [ float-vector-reps ] }
        { "ceiling" [ float-vector-reps ] }
        { "truncate" [ float-vector-reps ] }
        { "round" [ float-vector-reps ] }
        { "round-even" [ float-vector-reps ] }
        { "bit-count" [ int-vector-reps ] }
        { "clz" [ int-vector-reps ] }
        { "ctz" [ int-vector-reps ] }
        { "bit-reverse" [ int-vector-reps ] }
        [ drop { } ]
    } case ;

:: %reverse-lane-bits ( DST SRC rep -- )
    DST SRC RBITv
    rep >size {
        { 0 [ ] }
        { 1 [ DST DST 16B REV16v ] }
        { 2 [ DST DST 16B REV32v ] }
        { 3 [ DST DST 16B REV64v ] }
    } case ;

:: %leading-lane-zeros ( DST SRC rep -- )
    rep >size 3 = [
        2 <iota> [| i |
            temp SRC i D[] UMOV
            temp temp CLZ
            fp-temp i D[] temp INS
        ] each
        DST fp-temp 16B MOVv
    ] [ DST SRC rep >shape CLZv ] if ;

:: %reduce-vector ( DST SRC op rep -- )
    rep int-vector-rep? [
        op "min-element" =
        [ fp-temp SRC rep [ SMINV ] [ UMINV ] signed/unsigned ]
        [ fp-temp SRC rep [ SMAXV ] [ UMAXV ] signed/unsigned ] if
        DST fp-temp 0 rep >size <vector-element> rep >shape DUP
    ] [
        rep float-4-rep = [
            fp-temp SRC 4S op "min-element" = [ FMINNMV ] [ FMAXNMV ] if
            DST fp-temp 0 2 <vector-element> 4S DUP
        ] [
            fp-temp SRC 2D op "min-element" = [ FMINNMP ] [ FMAXNMP ] if
            DST fp-temp 0 3 <vector-element> 2D DUP
        ] if
    ] if ;

M:: arm.64 %unary-vector-function ( DST SRC op rep -- )
    op {
        { "min-element" [ DST SRC op rep %reduce-vector ] }
        { "max-element" [ DST SRC op rep %reduce-vector ] }
        { "floor" [ DST SRC rep >shape FRINTMv ] }
        { "ceiling" [ DST SRC rep >shape FRINTPv ] }
        { "truncate" [ DST SRC rep >shape FRINTZv ] }
        { "round" [ DST SRC rep >shape FRINTAv ] }
        { "round-even" [ DST SRC rep >shape FRINTNv ] }
        { "bit-count" [
            DST SRC 16B CNTv
            rep >size <iota> [| size | DST DST size 1 <vector-shape> UADDLP ] each
        ] }
        { "clz" [ DST SRC rep %leading-lane-zeros ] }
        { "ctz" [ fp-temp2 SRC rep %reverse-lane-bits DST fp-temp2 rep %leading-lane-zeros ] }
        { "bit-reverse" [ DST SRC rep %reverse-lane-bits ] }
    } case ;

M: arm.64 %binary-vector-function-reps
    { { "shift" [ int-vector-reps ] } { "absdiff" [ int-vector-reps ] } [ drop { } ] } case ;

:: %lane-shift-counts ( COUNT rep -- )
    rep >size 3 = [
        2 <iota> [| i |
            temp COUNT i D[] UMOV
            temp2 64 MOV
            temp temp2 CMP
            temp temp temp2 LT CSEL
            temp2 -64 (%load-immediate)
            temp temp2 CMP
            temp temp temp2 GT CSEL
            fp-temp i D[] temp INS
        ] each
    ] [
        temp rep rep-bit-width MOV
        fp-temp2 temp rep >shape DUP
        fp-temp COUNT fp-temp2 rep >shape SMIN
        temp rep rep-bit-width neg (%load-immediate)
        fp-temp2 temp rep >shape DUP
        fp-temp fp-temp fp-temp2 rep >shape SMAX
    ] if ;

M:: arm.64 %binary-vector-function ( DST A B op rep -- )
    op {
        { "shift" [ B rep %lane-shift-counts DST A fp-temp rep [ SSHL ] [ USHL ] signed/unsigned ] }
        { "absdiff" [
            rep >size 3 = [
                fp-temp A B 2D SUBv
                fp-temp2 B A 2D SUBv
                DST A B rep [ CMGT ] [ CMHI ] signed/unsigned
                DST fp-temp fp-temp2 16B BSLv
            ] [ DST A B rep [ SABD ] [ UABD ] signed/unsigned ] if
        ] }
    } case ;

M: arm.64 %fma-vector-reps float-vector-reps ;
M:: arm.64 %fma-vector ( DST A B C rep -- )
    DST A eq? not DST B eq? not and [
        DST C eq? [ DST C 16B MOVv ] unless
        DST A B rep >shape FMLAv
    ] [
        fp-temp C 16B MOVv
        fp-temp A B rep >shape FMLAv
        DST fp-temp 16B MOVv
    ] if ;

M: arm.64 %mul-wide-vector-reps
    { char-16-rep uchar-16-rep short-8-rep ushort-8-rep int-4-rep uint-4-rep } ;
M:: arm.64 %mul-wide-vector ( DST A B high? rep -- )
    high? [ DST A B rep [ SMULL2 ] [ UMULL2 ] signed/unsigned ]
    [ DST A B rep [ SMULL ] [ UMULL ] signed/unsigned ] if ;

M: arm.64 %blend-vector-reps vector-reps ;
M:: arm.64 %blend-vector ( DST MASK YES NO rep -- )
    DST YES eq? not DST NO eq? not and [
        DST MASK eq? [ DST MASK 16B MOVv ] unless
        DST YES NO 16B BSLv
    ] [
        fp-temp MASK 16B MOVv
        fp-temp YES NO 16B BSLv
        DST fp-temp 16B MOVv
    ] if ;
