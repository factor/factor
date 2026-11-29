! Copyright (C) 2007, 2011 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs compiler.codegen.relocation
compiler.constants kernel layouts locals make math namespaces
sequences vectors ;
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

:: add-binary-literal ( obj -- label )
    binary-literal-table get :> tbl
    tbl [ first obj = ] find nip
    [ second ] [
        <label> :> lbl
        obj lbl 2array tbl push
        lbl
    ] if* ;

: rel-binary-literal ( literal class -- )
    [ add-binary-literal ] dip label-fixup ;

: emit-data ( obj label -- )
    over length align-code resolve-label % ;

: emit-binary-literals ( -- )
    binary-literal-table get [ emit-data ] assoc-each ;

SYMBOL: dlsym-literal-table

:: add-dlsym-literal ( symbols dll -- label )
    dlsym-literal-table get dup vector?
    [ drop V{ } clone dup dlsym-literal-table set ] unless :> tbl
    tbl [ [ first symbols = ] [ second dll = ] bi and ] find nip
    [ third ] [
        <label> :> lbl
        symbols dll lbl 3array tbl push
        lbl
    ] if* ;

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

SYMBOL: reference-literal-table

:: add-reference-literal ( obj -- label )
    reference-literal-table get dup vector?
    [ drop V{ } clone dup reference-literal-table set ] unless :> tbl
    tbl [ first obj eq? ] find nip
    [ second ] [
        <label> :> lbl
        obj lbl 2array tbl push
        lbl
    ] if* ;

: rel-reference-literal ( obj class -- )
    [ add-reference-literal ] dip label-fixup ;

: emit-reference-literal ( obj label -- )
    cell align-code resolve-label
    cell 0 <repetition> %
    rc-absolute-cell rel-literal ;

: emit-reference-literals ( -- )
    reference-literal-table get dup vector? [
        [ first2 emit-reference-literal ] each
    ] [ drop ] if ;
