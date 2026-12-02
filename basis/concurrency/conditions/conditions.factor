! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors calendar deques dlists kernel locals
math math.order system threads threads.private ;
IN: concurrency.conditions

! Keep one deadline across predicate rechecks and unrelated wakeups.
TUPLE: deadline nanos ;
GENERIC: >deadline ( timeout -- deadline/f )
M: f >deadline ;
M: deadline >deadline ;
M: real >deadline nano-count + deadline boa ;
M: duration >deadline duration>nanoseconds >deadline ;

: remaining-timeout ( timeout -- timeout' )
    dup deadline? [ nanos>> nano-count - 0 max ] when ;

: notify-1 ( deque -- )
    dup deque-empty? [ drop ] [ pop-back resume-now ] if ; inline

: notify-all ( deque -- )
    [ dup deque-empty? ] [ dup pop-front resume-now ] until drop ; inline

ERROR: timed-out-error timer ;

<PRIVATE

TUPLE: wait-timeout { thread thread } node queue ;

M: wait-timeout expire-sleep
    [ thread>> f >>sleep-entry ]
    [ [ node>> ] [ queue>> ] bi delete-node ] bi
    t swap resume-with ;

:: schedule-wait-timeout ( queue deadline -- )
    deadline nanos>> :> nanos
    nanos nano-count <= [ deadline timed-out-error ] when
    self queue push-front* :> node
    self node queue wait-timeout boa :> wt
    wt nanos schedule-sleep-entry self sleep-entry<< ;

PRIVATE>

: queue ( queue -- )
    [ self ] dip push-front ; inline

: wait ( queue timeout status -- )
    over [
        [ >deadline dup [ schedule-wait-timeout ] dip ] dip
        suspend [ timed-out-error ] [ drop ] if
    ] [
        [ drop queue ] dip suspend drop
    ] if ; inline
