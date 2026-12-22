! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs compiler.cfg.builder.blocks compiler.cfg.hats
compiler.cfg.stacks compiler.tree.propagation.info cpu.architecture
kernel layouts math math.intervals sequences ;
IN: compiler.cfg.intrinsics.float

: emit-float-ordered-comparison ( cc -- )
    '[ _ ^^compare-float-ordered ] binary-op ; inline

: emit-float-unordered-comparison ( cc -- )
    '[ _ ^^compare-float-unordered ] binary-op ; inline

<PRIVATE

: float>fixnum-in-range-interval? ( info -- ? )
    dup non-nan-info? [
        interval>> dup interval? [
            most-negative-fixnum >float
            most-positive-fixnum 1 + >float [a,b) interval-subset?
        ] [ drop f ] if
    ] [ drop f ] if ;

: float>fixnum-in-range? ( #call -- ? )
    dup info>> [
        dup "float>fixnum-in-range?" swap at [
            2drop t
        ] [
            drop node-input-infos first float>fixnum-in-range-interval?
        ] if
    ] [ drop f ] if* ;

PRIVATE>

: emit-float>fixnum ( block #call -- block' )
    dup float>fixnum-in-range? [
        drop [ ^^float>integer ] unary-op
    ] [
        has-float>fixnum? [
            drop [ ^^float>fixnum ] unary-op
        ] [
            emit-primitive
        ] if
    ] if ;
