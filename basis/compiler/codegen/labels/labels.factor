! Copyright (C) 2007, 2011 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators
compiler.codegen.relocation compiler.constants hashtables
hashtables.identity kernel layouts locals make math math.order
namespaces sequences vectors ;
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

: compute-absolute-label ( label-fixup -- )
    [ compute-target neg add-literal ]
    [ [ class>> rt-here ] [ offset>> ] bi add-relocation-at ] bi ;

: check-relative-label ( class offset target -- )
    swap - 4 + swap {
        { rc-relative-arm-b.cond/ldr [
            dup -0x100000 0xFFFFC between?
            swap 3 bitand zero? and
            [ "ARM64 literal/branch offset out of range" throw ] unless
        ] }
        { rc-relative-arm-b [
            dup -0x8000000 0x7FFFFFC between?
            swap 3 bitand zero? and
            [ "ARM64 branch offset out of range" throw ] unless
        ] }
        [ 2drop ]
    } case ;

: compute-labels ( label-fixups -- labels' )
    dup length 3 * <vector> [
        swap [| vec fixup |
            fixup class>> rc-absolute? [
                fixup compute-absolute-label
            ] [
                fixup class>> :> class
                fixup offset>> :> offset
                fixup compute-target :> target
                class offset target check-relative-label
                class vec push
                offset vec push
                target vec push
            ] if
        ] with each
    ] keep >array ;

SYMBOL: literal-pool-start
SYMBOL: literal-pool-bytes
SYMBOL: binary-literal-table
SYMBOL: binary-literal-index
SYMBOL: dlsym-literal-table
SYMBOL: dlsym-literal-index
SYMBOL: reference-literal-table
SYMBOL: reference-literal-index

: note-literal-pool-use ( bytes -- )
    literal-pool-start get [ compiled-offset literal-pool-start set ] unless
    literal-pool-bytes [ 0 or + ] change ;

: literal-pool-span ( -- n )
    literal-pool-start get [
        compiled-offset swap - literal-pool-bytes get 0 or +
    ] [ 0 ] if* ;

: literal-pool-near-limit? ( -- ? )
    literal-pool-start get [ drop literal-pool-span 0xC0000 >= ] [ f ] if* ;

: literal-pool-within-range? ( -- ? )
    literal-pool-start get [ drop literal-pool-span 0xE0000 < ] [ t ] if* ;

: reset-literal-pools ( -- )
    f literal-pool-start set
    0 literal-pool-bytes set
    binary-literal-table get [ delete-all ] when*
    f binary-literal-index set
    dlsym-literal-table get vector? [ t dlsym-literal-table set ] when
    f dlsym-literal-index set
    reference-literal-table get vector? [ t reference-literal-table set ] when
    f reference-literal-index set ;

:: add-binary-literal ( obj -- label )
    binary-literal-table get :> tbl
    binary-literal-index get :> idx
    idx [ obj swap at ] [
        tbl length 8 >= [
            tbl length 2 * <hashtable> :> new-idx
            tbl [ first2 swap new-idx set-at ] each
            new-idx binary-literal-index set
            obj new-idx at
        ] [
            tbl [ first obj = ] find nip [ second ] [ f ] if*
        ] if
    ] if*
    [ ] [
        obj length 2 * note-literal-pool-use
        <label> :> lbl
        obj lbl 2array tbl push
        binary-literal-index get [ lbl obj rot set-at ] when*
        lbl
    ] if* ;

: rel-binary-literal ( literal class -- )
    [ add-binary-literal ] dip label-fixup ;

: emit-data ( obj label -- )
    over length align-code resolve-label % ;

: emit-binary-literals ( -- )
    binary-literal-table get [ emit-data ] assoc-each ;

:: add-dlsym-literal ( symbols dll -- label )
    dlsym-literal-table get dup vector?
    [ drop V{ } clone dup dlsym-literal-table set ] unless :> tbl
    dlsym-literal-index get :> idx
    idx [ symbols dll 2array swap at ] [
        tbl length 8 >= [
            tbl length 2 * <hashtable> :> new-idx
            tbl [ first3 [ 2array ] dip swap new-idx set-at ] each
            new-idx dlsym-literal-index set
            symbols dll 2array new-idx at
        ] [
            tbl [ [ first symbols = ] [ second dll = ] bi and ] find nip
            [ third ] [ f ] if*
        ] if
    ] if*
    [ ] [
        cell 2 * note-literal-pool-use
        <label> :> lbl
        symbols dll lbl 3array tbl push
        dlsym-literal-index get [ lbl symbols dll 2array rot set-at ] when*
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

:: add-reference-literal ( obj -- label )
    reference-literal-table get dup vector?
    [ drop V{ } clone dup reference-literal-table set ] unless :> tbl
    reference-literal-index get :> idx
    idx [ obj swap at ] [
        tbl length 8 >= [
            tbl length 2 * <identity-hashtable> :> new-idx
            tbl [ first2 swap new-idx set-at ] each
            new-idx reference-literal-index set
            obj new-idx at
        ] [
            tbl [ first obj eq? ] find nip [ second ] [ f ] if*
        ] if
    ] if*
    [ ] [
        cell 2 * note-literal-pool-use
        <label> :> lbl
        obj lbl 2array tbl push
        reference-literal-index get [ lbl obj rot set-at ] when*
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
