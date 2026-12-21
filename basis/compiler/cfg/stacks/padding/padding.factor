! Copyright (C) 2015 Björn Lindqvist.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs compiler.cfg.dataflow-analysis
compiler.cfg.instructions compiler.cfg.linearization
compiler.cfg.rpo compiler.cfg.stacks.local kernel math
math.order namespaces sequences ;
QUALIFIED: sets
IN: compiler.cfg.stacks.padding

! !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
! !! Stack
! !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!

: register-write ( n stack -- stack' )
    dup second empty? [ nip ] [ first2 swapd remove 2array ] if ;

: combine-stacks ( stacks -- stack )
    dup length 1 = [ first ] [
        [ first first ] [
            dup [ second empty? ] all?
            [ drop { } ] [ [ second ] map sets:union-all ] if
        ] bi 2array
    ] if ;

: classify-read ( stack n -- val )
    swap 2dup second member? [ 2drop 2 ] [ first >= [ 1 ] [ 0 ] if ] if ;

: shift-stack ( n stack -- stack' )
    over 0 <= over second empty? and [
        first2 [ + ] dip 2array
    ] [
        first2 pick '[ _ + ] map [ 0 >= ] filter pick 0 max <iota> sets:union
        [ + ] dip 2array
    ] if ;

! !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
! !! States
! !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
ERROR: vacant-when-calling seq ;

CONSTANT: initial-state { { 0 { } } { 0 { } } }

: apply-stack-op ( state insn quote: ( n stack -- stack' ) -- state' )
    [ [ first2 ] dip loc>> >loc< ] dip
    [ '[ rot @ swap ] ] [ '[ swap @ ] ] bi if 2array ; inline

: combine-states ( states -- state )
    dup empty? [ drop initial-state ] [
        dup length 1 = [ first ] [ flip [ combine-stacks ] map ] if
    ] if ;

: live-location ( state insn -- state' )
    [ register-write ] apply-stack-op ;

: ensure-no-vacant ( state -- )
    [ second ] map dup { { } { } } = [ drop ] [ vacant-when-calling ] if ;

: all-live ( state -- state' )
    dup [ second empty? ] all? [ ] [ [ first { } 2array ] map ] if ;

GENERIC: visit-insn ( state insn -- state' )

M: ##inc visit-insn ( state insn -- state' )
    [ shift-stack ] apply-stack-op ;

M: ##replace-imm visit-insn live-location ;
M: ##replace visit-insn live-location ;
M: ##clear visit-insn live-location ;

M: ##call visit-insn ( state insn -- state' )
    drop dup ensure-no-vacant ;

M: gc-check-insn visit-insn ( state insn -- state' )
    drop all-live ;

M: gc-map-insn visit-insn ( state insn -- state' )
    drop ;

ERROR: vacant-peek insn ;

: underflowable-peek? ( state peek -- ? )
    2dup loc>> >loc< swap [ 0 1 ? swap nth ] dip classify-read
    dup 2 = [ drop vacant-peek ] [ 2nip 1 = ] if ;

M: ##peek visit-insn ( state insn -- state )
    dup loc>> n>> 0 >= t assert=
    dupd underflowable-peek? [ all-live ] when ;

M: insn visit-insn ( state insn -- state' )
    drop ;

FORWARD-ANALYSIS: padding

SYMBOL: stack-record
SYMBOL: record-all-stack-states?

: register-stack-state ( state insn -- )
    record-all-stack-states? get [
        insn#>> stack-record get set-at
    ] [
        dup dup ##peek? [ drop t ] [ gc-map-insn? ] if [
            insn#>> stack-record get set-at
        ] [ 2drop ] if
    ] if ;

: visit-insns ( insns state -- state' )
    [ [ register-stack-state ] [ visit-insn ] 2bi ] reduce ;

M: padding transfer-set ( in-set bb dfa -- out-set )
    drop instructions>> swap visit-insns ;

M: padding ignore-block? ( bb dfa -- ? )
    2drop f ;

M: padding join-sets ( sets bb dfa -- set )
    2drop combine-states ;

: uniquely-number-instructions ( cfg -- )
    cfg>insns [ swap insn#<< ] each-index ;

: uniquely-number-instructions-fast ( cfg -- )
    0 swap post-order [
        instructions>> [
            dupd insn#<< 1 +
        ] each
    ] each drop ;

: (trace-stack-state) ( cfg record-all? -- assoc )
    dup record-all-stack-states? set
    H{ } clone stack-record set
    [ [ uniquely-number-instructions ] [ uniquely-number-instructions-fast ] if ]
    [ drop compute-padding-sets ] 2bi
    stack-record get ;

: trace-stack-state ( cfg -- assoc )
    t (trace-stack-state) ;

: trace-clearing-stack-state ( cfg -- assoc )
    f (trace-stack-state) ;
