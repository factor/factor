! Copyright (C) 2005, 2008 Chris Double, Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors boxes concurrency.conditions continuations
dlists kernel threads typed vocabs.loader ;
IN: concurrency.promises

TUPLE: promise { box box } { threads dlist } ;

: <promise> ( -- promise )
    <box> <dlist> promise boa ;

TYPED: promise-fulfilled? ( promise: promise -- ? )
    box>> occupied>> ;

ERROR: promise-already-fulfilled promise ;

<PRIVATE

! Terminal thread notifications must not yield before the thread stops:
! queued workers would otherwise each retain a native context.
TYPED: (fulfill) ( value promise: promise -- )
    [ box>> ] keep over occupied>> [
        promise-already-fulfilled
    ] [
        [ >box ] [ threads>> notify-all ] bi*
    ] if ;

PRIVATE>

: fulfill ( value promise -- )
    (fulfill) yield ;

TYPED: block-if-empty ( promise: promise timeout -- promise )
    over box>> occupied>> [ drop ] [
        >deadline
        [ over box>> occupied>> ]
        [ 2dup [ threads>> ] dip "promise" wait ] until drop
    ] if ;

TYPED: ?promise-timeout ( promise: promise timeout -- result )
    block-if-empty box>> check-box value>> ;

: ?promise ( promise -- result )
    f ?promise-timeout ;

M: promise send-linked-error
    dup promise-fulfilled? [ 2drop ] [ (fulfill) ] if ;
