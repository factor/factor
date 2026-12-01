! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien arrays classes.algebra combinators
combinators.short-circuit compiler.cfg.builder.blocks
compiler.cfg.comparisons compiler.cfg.hats compiler.cfg.instructions
compiler.cfg.stacks compiler.tree.propagation.info cpu.architecture
kernel layouts math namespaces sequences ;
IN: compiler.cfg.intrinsics.alien

:: emit-box-int64 ( block vreg signed? -- block' )
    signed? [
        vreg tag-bits get ^^shl-imm tag-bits get ^^sar-imm
        dup vreg cc= ##compare-integer-branch,
    ] [
        vreg cell-bits tag-bits get - 1 - ^^shr-imm
        0 cc= ##compare-integer-imm-branch,
        f
    ] if :> sign-ext
    signed? "from_signed_8" "from_unsigned_8" ? :> boxer
    block [
        [
            ! Keep `vreg` out of the ##phi SCC so representation selection
            ! never coerces the full 64-bit `vreg` to tagged-rep (which
            ! would shift off the top `tag-bits` bits before the range
            ! check and before `##box`).
            sign-ext [ vreg tag-bits get ^^shl-imm tag-bits get ^^sar-imm ] unless*
            ds-push
        ] with-branch
    ] [
        [ vreg boxer int-rep <gc-map> ^^box ds-push ] with-branch
    ] bi 2array
    block swap emit-conditional ;

: emit-<displaced-alien>? ( node -- ? )
    node-input-infos {
        [ first class>> fixnum class<= ]
        [ second class>> c-ptr class<= ]
    } 1&& ;

: emit-<displaced-alien> ( block node -- block' )
    dup emit-<displaced-alien>? [
        '[
            _ node-input-infos second class>>
            ^^box-displaced-alien
        ] binary-op
    ] [ emit-primitive ] if ;

:: inline-accessor ( block #call quot test -- block' )
    #call node-input-infos :> infos
    infos test call
    [ infos quot call block ]
    [ block #call emit-primitive ] if ; inline

: inline-load-memory? ( infos -- ? )
    {
        [ first class>> c-ptr class<= ]
        [ second class>> fixnum class<= ]
    } 1&& ;

: prepare-accessor ( base offset info -- base offset )
    class>> swap [ ^^unbox-c-ptr ] dip ^^add 0 ;

: prepare-load-memory ( infos -- base offset )
    [ 2inputs ] dip first prepare-accessor ;

: (emit-load-memory) ( block node rep c-type quot -- block' )
    '[ prepare-load-memory _ _ ^^load-memory-imm @ ds-push ]
    [ inline-load-memory? ]
    inline-accessor ; inline

: emit-load-memory ( block node rep c-type -- block' )
    [ ] (emit-load-memory) ;

: emit-alien-cell ( block node -- block' )
    int-rep f [ ^^box-alien ] (emit-load-memory) ;

:: emit-load-memory-64 ( block node signed? -- block' )
    node node-input-infos :> infos
    infos inline-load-memory? [
        infos prepare-load-memory int-rep f ^^load-memory-imm :> val
        block val signed? emit-box-int64
    ] [
        block node emit-primitive
    ] if ;

: inline-store-memory? ( infos class -- ? )
    '[ first class>> _ class<= ]
    [ second class>> c-ptr class<= ]
    [ third class>> fixnum class<= ]
    tri and and ;

: prepare-store-memory ( infos -- value base offset )
    [ 3inputs ] dip second prepare-accessor ;

:: (emit-store-memory) ( block node rep c-type prepare-quot test-quot -- block' )
    block node
    [ prepare-quot call rep c-type ##store-memory-imm, ]
    [ test-quot call inline-store-memory? ]
    inline-accessor ; inline

:: emit-store-memory ( block node rep c-type -- block' )
    block node rep c-type
    [ prepare-store-memory ]
    [
        rep {
            { int-rep [ fixnum ] }
            { float-rep [ float ] }
            { double-rep [ float ] }
        } case
    ]
    (emit-store-memory) ;

: emit-store-memory-64 ( block node -- block' )
    int-rep f emit-store-memory ;

: emit-set-alien-cell ( block node -- block' )
    int-rep f
    [
        [ first class>> ] [ prepare-store-memory ] bi
        [ swap ^^unbox-c-ptr ] 2dip
    ]
    [ pinned-c-ptr ]
    (emit-store-memory) ;
