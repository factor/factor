! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays classes.algebra combinators
compiler.cfg.comparisons compiler.cfg.instructions
compiler.cfg.instructions.syntax
compiler.cfg.value-numbering.graph generic.parser kernel make
math namespaces quotations sequences sequences.private sets
slots words ;
IN: compiler.cfg.value-numbering.expressions

<<

GENERIC: >expr ( insn -- expr )

CONSTANT: commutative-binary-insns {
    ##add ##mul ##and ##or ##xor ##min ##max
    ##add-float ##mul-float
}

CONSTANT: commutative-vector-insns {
    ##add-vector ##saturated-add-vector
    ##mul-vector ##mul-high-vector ##mul-horizontal-add-vector
    ##saturated-mul-vector ##avg-vector ##dot-vector ##sad-vector
    ##and-vector ##or-vector ##xor-vector
}

CONSTANT: commutative-compare-insns {
    ##compare ##compare-integer ##test
    ##compare-float-unordered ##compare-float-ordered
}

: input-values ( slot-specs -- slot-specs' )
    [ type>> { use literal } member-eq? ] filter ;

: slot->expr-quot ( slot-spec -- quot )
    [ name>> reader-word 1quotation ]
    [
        type>> {
            { use [ [ vreg>vn ] ] }
            { literal [ [ ] ] }
        } case
    ] bi append ;

: narray-quot ( length -- quot )
    [
        [ , [ f <array> ] % ]
        [
            dup <iota> [
                - 1 - , [ swap [ set-array-nth ] keep ] %
            ] with each
        ] bi
    ] [ ] make ;

: >expr-quot ( insn slot-specs -- quot )
    [
        [ literalize , \ swap , ]
        [
            [ [ slot->expr-quot ] map cleave>quot % ]
            [ length 1 + narray-quot % ]
            bi
        ] bi*
    ] [ ] make ;

: define->expr-method ( insn slot-specs -- )
    [ drop \ >expr create-method-in ] [ >expr-quot ] 2bi define ;

: define-commutative->expr ( insns body-quot -- )
    '[
        dup \ >expr create-method-in
        swap [ literalize , \ swap , _ % ] [ ] make
        define
    ] each ;

insn-classes get
[ foldable-insn class<= ] filter
{ ##copy ##load-integer ##load-reference } diff
commutative-binary-insns diff
commutative-vector-insns diff
commutative-compare-insns diff
[
    dup "insn-slots" word-prop input-values
    define->expr-method
] each

commutative-binary-insns [
    [ src1>> vreg>vn ] [ src2>> vreg>vn ] bi
    2dup > [ swap ] when
    3array
] define-commutative->expr

commutative-vector-insns [
    [ src1>> vreg>vn ] [ src2>> vreg>vn ] [ rep>> ] tri
    [ 2dup > [ swap ] when ] dip
    4array
] define-commutative->expr

commutative-compare-insns [
    [ src1>> vreg>vn ] [ src2>> vreg>vn ] [ cc>> ] tri
    [ 2dup > [ swap t ] [ f ] if ] dip swap [ swap-cc ] when
    4array
] define-commutative->expr

>>

TUPLE: integer-expr value ;

C: <integer-expr> integer-expr

TUPLE: reference-expr value ;

C: <reference-expr> reference-expr

M: reference-expr equal?
    over reference-expr? [
        [ value>> ] bi@
        2dup [ float? ] both?
        [ fp-bitwise= ] [ eq? ] if
    ] [ 2drop f ] if ;

M: reference-expr hashcode*
    nip value>> dup float? [ double>bits ] [ identity-hashcode ] if ;

M: insn >expr drop input-expr-counter counter neg ;

M: ##copy >expr "Fail" throw ;

M: ##load-integer >expr val>> <integer-expr> ;

M: ##load-reference >expr obj>> <reference-expr> ;
