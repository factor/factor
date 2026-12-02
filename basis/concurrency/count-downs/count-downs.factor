! Copyright (C) 2008 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays concurrency.promises concurrency.promises.private
kernel locals math sequences threads ;
IN: concurrency.count-downs

! https://java.sun.com/j2se/1.5.0/docs/api/java/util/concurrent/CountDownLatch.html

TUPLE: count-down-tuple n promise ;

: count-down-check ( count-down -- )
    dup n>> zero? [
        promise>> dup promise-fulfilled? [ drop ] [ t swap (fulfill) ] if
    ] [ drop ] if ;

ERROR: invalid-count-down-count count ;

: <count-down> ( n -- count-down )
    dup integer? [ dup 0 < [ invalid-count-down-count ] when ] [
        invalid-count-down-count
    ] if
    <promise> \ count-down-tuple boa
    dup count-down-check ;

ERROR: count-down-already-done ;

: count-down ( count-down -- )
    dup n>> dup zero?
    [ count-down-already-done ]
    [ 1 - >>n count-down-check ] if ;

: await-timeout ( count-down timeout -- )
    [ promise>> ] dip ?promise-timeout ?linked t assert= ;

: await ( count-down -- )
    f await-timeout ;

ERROR: count-down-stage-stopped thread ;

:: spawn-stage ( quot count-down -- )
    f 1array :> done?
    [ quot call t 0 done? set-nth count-down count-down ]
    "Count down stage" count-down promise>> <linked-thread>
        [
            done? first [
                self \ count-down-stage-stopped boa self <linked-error>
                count-down promise>> send-linked-error
            ] unless
        ] >>exit-handler
    (spawn) ;
