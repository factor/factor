! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors classes.algebra classes.struct
compiler.cfg.builder.blocks compiler.cfg.comparisons
compiler.cfg.hats compiler.cfg.instructions compiler.cfg.stacks
compiler.constants compiler.tree.propagation.info
cpu.architecture kernel layouts math namespaces sequences vm ;
IN: compiler.cfg.intrinsics.misc

: emit-tag ( -- )
    [ ^^tagged>integer tag-mask get ^^and-imm ] unary-op ;

: emit-eq ( node -- )
    node-input-infos first2 [ class>> fixnum class<= ] both?
    [ [ cc= ^^compare-integer ] binary-op ] [ [ cc= ^^compare ] binary-op ] if ;

: literal-integer-info ( info -- n/f )
    literal>> dup integer? [ drop f ] unless ; inline

: emit-special-object ( block node -- block' )
    [ node-input-infos first literal-integer-info ]
    [
        ds-drop
        vm-special-object-offset ^^vm-field
        ds-push
    ] [ emit-primitive ] ?if ;

: emit-set-special-object ( block node -- block' )
    [ node-input-infos second literal-integer-info ]
    [
        ds-drop
        [ ds-pop ] dip vm-special-object-offset ##set-vm-field,
    ] [ emit-primitive ] ?if ;

: context-object-offset ( n -- n )
    cells "context-objects" context offset-of + ;

: emit-context-object ( block node -- block' )
    [ node-input-infos first literal-integer-info ] [
        "ctx" vm offset-of ^^vm-field
        ds-drop swap context-object-offset cell /i 0 ^^slot-imm ds-push
    ] [ emit-primitive ] ?if ;

: emit-set-context-object ( block node -- block' )
    [ node-input-infos second literal-integer-info ] [
        ds-drop ds-pop
        "ctx" vm offset-of ^^vm-field
        rot context-object-offset cell /i 0 ##set-slot-imm,
    ] [ emit-primitive ] ?if ;

! Keep numeric index 19 (OBJ_CURRENT_CALLBACK in vm/objects.hpp) so this
! vocabulary loads cleanly on pre-bootstrap images too.
: emit-current-callback ( -- )
    19 vm-special-object-offset ^^vm-field ds-push ;

: emit-identity-hashcode ( -- )
    [
        ^^tagged>integer
        tag-mask get bitnot ^^load-integer ^^and
        0 int-rep f ^^load-memory-imm
        hashcode-shift ^^shr-imm
    ] unary-op ;

: emit-local-allot ( block node -- block' )
    dup node-input-infos first2 [ literal>> ] bi@ 2dup [ integer? ] both?
    [ ds-drop ds-drop f ^^local-allot ^^box-alien ds-push drop ]
    [ 2drop emit-primitive ] if ;

: emit-cleanup-allot ( block node -- block' )
    drop [ drop ##no-tco, ] emit-trivial-block ;
