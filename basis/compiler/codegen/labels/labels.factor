! Copyright (C) 2007, 2011 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs compiler.codegen.relocation
compiler.constants kernel layouts make math namespaces sequences vectors ;
IN: compiler.codegen.labels

! Labels
SYMBOL: label-table

TUPLE: label offset ;

: <label> ( -- label ) label new ;
: define-label ( name -- ) <label> swap set ;

: resolve-label ( label/name -- )
    dup label? [ get ] unless
    compiled-offset >>offset drop ;

TUPLE: label-fixup-state { label label } { class integer } { offset integer } ;

: label-fixup ( label class -- )
    compiled-offset \ label-fixup-state boa label-table get push ;

: compute-target ( label-fixup -- offset )
    label>> offset>> [ "Unresolved label" throw ] unless* ;

: compute-relative-label ( label-fixup -- label )
    [ class>> ] [ offset>> ] [ compute-target ] tri 3array ;

: compute-absolute-label ( label-fixup -- )
    [ compute-target neg add-literal ]
    [ [ class>> rt-here ] [ offset>> ] bi add-relocation-at ] bi ;

: compute-labels ( label-fixups -- labels' )
    dup length 3 * <vector> [
        swap [
            dup class>> rc-absolute? [
                nip compute-absolute-label
            ] [
                [ class>> over push ]
                [ offset>> over push ]
                [ compute-target over push ] tri drop
            ] if
        ] with each
    ] keep >array ;

SYMBOL: binary-literal-table

: add-binary-literal ( obj -- label )
    <label> [ 2array binary-literal-table get push ] keep ;

: rel-binary-literal ( literal class -- )
    [ add-binary-literal ] dip label-fixup ;

: emit-data ( obj label -- )
    over length align-code resolve-label % ;

: emit-binary-literals ( -- )
    binary-literal-table get [ emit-data ] assoc-each ;

SYMBOL: dlsym-literal-table

: add-dlsym-literal ( symbols dll -- label )
    <label> [
        3array dlsym-literal-table get
        dup vector? [ drop V{ } clone dup dlsym-literal-table set ] unless
        push
    ] keep ;

: rel-dlsym-literal ( symbols dll class -- )
    [ add-dlsym-literal ] dip label-fixup ;

: emit-dlsym-literal ( symbols dll label -- )
    cell align-code resolve-label
    cell 0 <repetition> %
    rc-absolute-cell rel-dlsym ;

: emit-dlsym-literals ( -- )
    dlsym-literal-table get dup vector? [
        [ first3 emit-dlsym-literal ] each
    ] [ drop ] if ;
