! Copyright (C) 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors compiler.cfg.instructions
compiler.cfg.value-numbering.graph
compiler.cfg.value-numbering.rewrite cpu.architecture fry kernel
layouts locals math math.order namespaces ;
IN: compiler.cfg.value-numbering.slots

:: constant-slot-imm ( insn -- slot/f )
    insn slot>> vreg>insn :> slot-insn
    slot-insn ##load-integer? [
        slot-insn val>> insn scale>> shift :> scaled
        scaled cell mod zero? [
            scaled cell /i :> imm-slot
            insn tag>> :> tag
            tag 0 tag-mask get between?
            imm-slot cells tag - immediate-arithmetic? and
            imm-slot and
        ] [ f ] if
    ] [ f ] if ;

: simplify-slot-addressing? ( insn -- ? )
    complex-addressing?
    [ slot>> vreg>insn ##add-imm? ] [ drop f ] if ;

: simplify-slot-addressing ( insn -- insn/f )
    dup simplify-slot-addressing? [
        dup slot>> vreg>insn
        [ src1>> >>slot ]
        [ src2>> over scale>> '[ _ _ shift - ] change-tag ]
        bi
    ] [ drop f ] if ;

:: constant-slot ( insn slot -- insn' )
    insn dst>> insn obj>> slot insn tag>> ##slot-imm new-insn ;

:: constant-set-slot ( insn slot -- insn' )
    insn src>> insn obj>> slot insn tag>> ##set-slot-imm new-insn ;

:: constant-write-barrier ( insn slot -- insn' )
    insn src>> slot insn [ tag>> ] [ temp1>> ] [ temp2>> ] tri
    ##write-barrier-imm new-insn ;

M: ##slot rewrite
    dup constant-slot-imm [ constant-slot ] [ simplify-slot-addressing ] if* ;

M: ##set-slot rewrite
    dup constant-slot-imm [ constant-set-slot ] [ simplify-slot-addressing ] if* ;

M: ##write-barrier rewrite
    dup constant-slot-imm [ constant-write-barrier ] [ simplify-slot-addressing ] if* ;
