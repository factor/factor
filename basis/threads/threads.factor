! Copyright (C) 2004, 2011 Slava Pestov.
! Copyright (C) 2005 Mackenzie Straight.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.private arrays assocs boxes combinators
continuations continuations.private deques dlists hashtables
heaps kernel kernel.private math math.order namespaces
quotations sequences strings system vectors ;
IN: threads

<PRIVATE
PRIMITIVE: (set-context) ( obj context -- obj' )
PRIMITIVE: (set-context-and-delete) ( obj context -- * )
PRIMITIVE: (sleep) ( nanos -- )
PRIMITIVE: (start-context) ( obj quot -- obj' )
PRIMITIVE: (start-context-and-delete) ( obj quot -- * )

PRIMITIVE: context-object-for ( n context -- obj )

! Wrap sub-primitives; we don't want them inlined into callers
! since their behavior depends on what frames are on the callstack
: set-context ( obj context -- obj' )
    (set-context) ; inline

: start-context ( obj quot: ( obj -- * ) -- obj' )
    (start-context) ; inline

: set-context-and-delete ( obj context -- * )
    (set-context-and-delete) ; inline

: start-context-and-delete ( obj quot: ( obj -- * ) -- * )
    (start-context-and-delete) ; inline

! Context introspection
: namestack-for ( context -- namestack )
    [ CONTEXT-OBJ-NAMESTACK ] dip context-object-for
    [ global 1vector ] unless* ;

: catchstack-for ( context -- catchstack )
    [ CONTEXT-OBJ-CATCHSTACK ] dip context-object-for
    [ V{ } clone ] unless* ;

: continuation-for ( context -- continuation )
    {
        [ datastack-for ]
        [ callstack-for ]
        [ retainstack-for ]
        [ namestack-for ]
        [ catchstack-for ]
    } cleave <continuation> ;

PRIVATE>

SYMBOL: initial-thread

TUPLE: thread
    { name string }
    { quot callable initial: [ ] }
    { exit-handler callable initial: [ ] }
    { id integer }
    { context box }
    state
    runnable
    mailbox
    { variables maybe{ hashtable } }
    sleep-entry
    queued ;

: self ( -- thread )
    OBJ-CURRENT-THREAD special-object { thread } declare ; inline

: thread-continuation ( thread -- continuation )
    context>> check-box value>> continuation-for ;

! Thread-local storage
! Most threads never use thread-local variables. Allocate on namespace access,
! but allow reads of missing variables without creating a hashtable.
: tnamespace ( -- assoc )
    self dup variables>>
    [ nip ] [ H{ } clone >>variables variables>> ] if* ; inline

: tget ( key -- value )
    self variables>> at ;

: tset ( value key -- )
    tnamespace set-at ;

: tchange ( ..a key quot: ( ..a value -- ..b newvalue ) -- ..b )
    [ tnamespace ] dip change-at ; inline

: threads ( -- assoc )
    OBJ-THREADS special-object { hashtable } declare ; inline

: thread-registered? ( thread -- ? )
    id>> threads key? ;

<PRIVATE

: register-thread ( thread -- )
    dup id>> threads set-at ;

: unregister-thread ( thread -- )
    id>> threads delete-at ;

: set-self ( thread -- )
    OBJ-CURRENT-THREAD set-special-object ; inline

PRIVATE>

: run-queue ( -- dlist )
    OBJ-RUN-QUEUE special-object { dlist } declare ; inline

: sleep-queue ( -- heap )
    OBJ-SLEEP-QUEUE special-object { min-heap } declare ; inline

: waiting-callbacks ( -- assoc )
    OBJ-WAITING-CALLBACKS special-object { hashtable } declare ; inline

: new-thread ( quot name class -- thread )
    new
        swap >>name
        swap >>quot
        \ thread counter >>id
        <box> >>context ; inline

: <thread> ( quot name -- thread )
    \ thread new-thread ;

<PRIVATE

: cancel-sleep ( thread -- thread )
    [ [ sleep-queue heap-delete ] when* f ] change-sleep-entry ; inline

SYMBOL: resume-now-count
CONSTANT: max-consecutive-resume-now 64

: enqueue-back ( thread -- )
    cancel-sleep dup queued>> [ drop ] [
        t >>queued f >>state run-queue push-back
    ] if ; inline

PRIVATE>

: resume ( thread -- )
    cancel-sleep dup queued>> [ drop ] [
        t >>queued f >>state run-queue push-front
    ] if ;

: resume-now ( thread -- )
    cancel-sleep dup queued>> [ drop ] [
        t >>queued f >>state
        resume-now-count get-global 0 or dup max-consecutive-resume-now < [
            1 + resume-now-count set-global
            run-queue push-back
        ] [
            drop 0 resume-now-count set-global
            run-queue push-front
        ] if
    ] if ;

: resume-with ( obj thread -- )
    cancel-sleep dup queued>> [ 2drop ] [
        t >>queued f >>state 2array run-queue push-front
    ] if ;

: sleep-time ( -- nanos/f )
    {
        { [ current-callback waiting-callbacks key? ] [ 0 ] }
        { [ run-queue deque-empty? not ] [ 0 ] }
        { [ sleep-queue heap-empty? ] [ f ] }
        [ sleep-queue heap-peek nip nano-count [-] ]
    } cond ;

<PRIVATE

: sleep-state? ( state -- ? )
    dup "sleep" = [ drop t ] [ "standby" = ] if ; inline

PRIVATE>

: interrupt ( thread -- )
    dup state>> sleep-state? [ resume ] [ drop ] if ;

DEFER: stop

<PRIVATE

: schedule-sleep-entry ( obj dt -- entry )
    sleep-queue heap-push* ; inline

: schedule-sleep ( thread dt -- )
    dupd schedule-sleep-entry >>sleep-entry drop ;

GENERIC: expire-sleep ( obj -- )

M: thread expire-sleep
    f >>sleep-entry resume ;

: (expire-sleep-loop) ( now -- )
    sleep-queue dup heap-empty? [
        2drop
    ] [
        2dup heap-peek nip >= [
            heap-pop drop expire-sleep (expire-sleep-loop)
        ] [
            2drop
        ] if
    ] if ; inline recursive

: expire-sleep-loop ( -- )
    sleep-queue heap-empty? [
        nano-count (expire-sleep-loop)
    ] unless ;

CONSTANT: [start]
    [
        set-namestack
        init-catchstack
        self quot>> call
        stop
    ]

GENERIC: (next) ( obj thread -- obj' )

M: thread (next)
    dup runnable>> [
        [ context>> box> ] keep set-self set-context
    ] [
        t >>runnable set-self [start] start-context
    ] if ;

: (stop) ( obj thread -- * )
    dup runnable>> [
        [ context>> box> ] keep set-self set-context-and-delete
    ] [
        t >>runnable set-self [start] start-context-and-delete
    ] if ;

: wake-up-callbacks ( -- )
    current-callback waiting-callbacks delete-at*
    [ enqueue-back ] [ drop ] if ;

: next ( -- obj thread )
    expire-sleep-loop
    wake-up-callbacks
    run-queue pop-back
    dup array? [ first2 ] [ [ f ] dip ] if
    f >>queued
    f >>state ;

PRIVATE>

: run-exit-handler ( thread -- )
    [ exit-handler>> ] [ [ ] >>exit-handler drop ] bi
    dup quotation? [ dup empty? ] [ f ] if [ drop ] [
        CONTEXT-OBJ-CATCHSTACK context-object [ init-catchstack ] unless
        [ call( -- ) ] [ 2drop ] recover
    ] if ;

: stop ( -- * )
    self [
        run-exit-handler
    ] [
        f >>runnable
        f >>queued
        f >>state
        cancel-sleep
        unregister-thread
    ] bi
    next (stop) ;

: suspend ( state -- obj )
    self swap >>state
    next dup pick eq? [
        drop nip
    ] [
        [ context swap context>> >box ] 2dip (next)
    ] if ;

: yield ( -- )
    expire-sleep-loop
    self resume f suspend drop ;

<PRIVATE

CONSTANT: drain-budget-nanos 8,000,000 ! 8 ms

: drain-run-queue ( -- )
    0 resume-now-count set-global
    nano-count drain-budget-nanos +
    [ dup nano-count > sleep-time 0 = and ] [ yield ] while drop ;

PRIVATE>

GENERIC: sleep-until ( n/f -- )

M: integer sleep-until
    dup nano-count <= [ drop yield ] [
        [ self ] dip schedule-sleep "sleep" suspend drop
    ] if ;

M: f sleep-until
    drop "standby" suspend drop ;

GENERIC: sleep ( dt -- )

M: real sleep
    {
        { [ dup 1/0. = ] [ drop f sleep-until ] }
        { [ dup 0 > ] [ >integer nano-count + sleep-until ] }
        [ drop yield ]
    } cond ;

: (spawn) ( thread -- )
    [ register-thread ] [ [ get-namestack ] dip resume-with ] bi ;

: spawn ( quot name -- thread )
    <thread> [ (spawn) ] keep ;

: spawn-server ( quot name -- thread )
    [ '[ _ loop ] ] dip spawn ;

: in-thread ( quot -- )
    [ get-datastack ] dip
    '[ _ set-datastack @ ]
    "Thread" spawn drop ;

<PRIVATE

: init-thread-state ( -- )
    H{ } clone OBJ-THREADS set-special-object
    <dlist> OBJ-RUN-QUEUE set-special-object
    <min-heap> OBJ-SLEEP-QUEUE set-special-object
    H{ } clone OBJ-WAITING-CALLBACKS set-special-object
    0 resume-now-count set-global ;

: init-initial-thread ( -- )
    [ ] "Initial" <thread>
    t >>runnable
    [ initial-thread set-global ]
    [ register-thread ]
    [ set-self ]
    tri ;

: init-threads ( -- )
    init-thread-state
    init-initial-thread ;

: wait-for-callback ( callback -- )
    self swap waiting-callbacks set-at
    "Callback return" suspend drop ;

PRIVATE>

TUPLE: linked-error error thread ;

C: <linked-error> linked-error

: ?linked ( message -- message )
    dup linked-error? [ rethrow ] when ;

GENERIC: send-linked-error ( linked-error object -- )

TUPLE: linked-thread < thread supervisor ;

M: linked-thread error-in-thread
    [ [ <linked-error> ] [ supervisor>> ] bi send-linked-error ]
    [ 3drop ] recover stop ;

: <linked-thread> ( quot name object -- thread )
    [ linked-thread new-thread ] dip >>supervisor ;

: spawn-linked-to ( quot name object -- thread )
    <linked-thread> [ (spawn) ] keep ;

STARTUP-HOOK: init-threads
