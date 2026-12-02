! Copyright (C) 2005, 2008 Slava Pestov, Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.

USING: accessors calendar continuations kernel math quotations system threads ;

IN: timers

TUPLE: timer
    { quot callable initial: [ ] }
    delay-nanos
    interval-nanos
    next-nanos
    quotation-running?
    thread ;

<PRIVATE

GENERIC: >nanoseconds ( obj -- duration/f )
M: f >nanoseconds ;
M: real >nanoseconds >integer ;
M: duration >nanoseconds duration>nanoseconds >integer ;

: delay-nanos ( timer -- n )
    delay-nanos>> 0 or nano-count + ;

: interval-nanos ( timer -- n/f )
    [ next-nanos>> nano-count over - ] [ interval-nanos>> ] bi
    [ dupd [ mod ] [ swap - ] bi + + ] [ 2drop f ] if* ;

: next-nanos ( timer -- timer n/f )
    dup thread>> self eq? [ dup next-nanos>> ] [ f ] if ;

: run-timer ( timer -- timer )
    dup interval-nanos >>next-nanos
    dup thread>> self eq? [ t >>quotation-running? ] when
    [ dup quot>> call( -- ) ]
    [ dup thread>> self eq? [ f >>quotation-running? ] when ] finally ;

: clear-timer-thread ( timer -- )
    dup thread>> self eq? [ f >>thread f >>quotation-running? ] when drop ;

: timer-loop ( timer -- )
    [
        [ next-nanos ] [
            dup nano-count <= [
                drop run-timer
                dup next-nanos>> [ yield ] [
                    dup clear-timer-thread
                ] if
            ] [
                sleep-until
            ] if
        ] while*
    ] [ clear-timer-thread ] finally ;

: ?interrupt ( thread timer -- )
    quotation-running?>> [ drop ] [ [ interrupt ] when* ] if ;

PRIVATE>

ERROR: timer-already-started timer ;
ERROR: invalid-timer-interval interval ;

<PRIVATE

: check-interval ( nanos/f -- nanos/f )
    dup [ dup 0 <= [ invalid-timer-interval ] when ] when ; inline

PRIVATE>

: <timer> ( quot delay-duration/f interval-duration/f -- timer )
    timer new
        swap >nanoseconds check-interval >>interval-nanos
        swap >nanoseconds >>delay-nanos
        swap >>quot ; inline

: start-timer ( timer -- )
    dup thread>> [ timer-already-started ] when
    f >>quotation-running?
    dup delay-nanos >>next-nanos
    dup '[ _ timer-loop ] "Timer" <thread>
    over '[ _ clear-timer-thread ] >>exit-handler
    [ >>thread drop ] [ (spawn) ] bi ;

: stop-timer ( timer -- )
    [ f ] change-thread ?interrupt ;

: restart-timer ( timer -- )
    dup thread>> [
        dup delay-nanos >>next-nanos
        [ thread>> ] [ ?interrupt ] bi
    ] [
        start-timer
    ] if ;

<PRIVATE

: (start-timer) ( quot start-duration interval-duration -- timer )
    <timer> [ start-timer ] keep ; inline

PRIVATE>

: every ( quot interval-duration -- timer )
    f swap (start-timer) ;

: later ( quot delay-duration -- timer )
    f (start-timer) ;

: delayed-every ( quot duration -- timer )
    dup (start-timer) ;
