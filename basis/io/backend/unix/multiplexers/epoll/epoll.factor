! Copyright (C) 2008, 2009 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors classes.struct combinators.short-circuit
continuations kernel destructors bit-arrays
sequences assocs specialized-arrays math math.order namespaces
libc literals locals fry unix unix.ffi unix.linux.epoll unix.time io.ports
io.backend.unix io.backend.unix.multiplexers ;
SPECIALIZED-ARRAY: epoll-event
IN: io.backend.unix.multiplexers.epoll

TUPLE: epoll-mx < mx events callbacks ;

! We read up to 256 events at a time. This is an arbitrary
! constant...
CONSTANT: max-events 256

: <epoll-mx> ( -- mx )
    [
        epoll-mx new-mx |dispose
            H{ } clone >>callbacks
            max-events <epoll-event-array> >>events
            EPOLL_CLOEXEC epoll_create1 dup io-error >>fd
    ] with-destructors ;

M: epoll-mx dispose* fd>> [ close-file ] when* ;

: make-event ( fd events -- event )
    epoll-event new
        swap >>events
        tuck data>> fd<< ;

:: do-epoll-ctl ( fd mx what events -- )
    mx fd>> what fd fd events make-event epoll_ctl io-error ;

:: try-epoll-ctl ( fd mx what events -- )
    mx fd>> what fd fd events make-event epoll_ctl 0 < [
        errno { EBADF ENOENT } member? [ throw-errno ] unless
    ] when ;

:: do-epoll-add ( fd mx events -- )
    fd mx reads>> key? EPOLLIN 0 ?
    fd mx writes>> key? EPOLLOUT 0 ? bitor :> existing
    fd mx existing zero? EPOLL_CTL_ADD EPOLL_CTL_MOD ?
    existing events bitor EPOLLONESHOT bitor do-epoll-ctl ;

: do-epoll-del ( fd mx events -- )
    EPOLL_CTL_DEL swap try-epoll-ctl ;

M: epoll-mx add-input-callback
    [ EPOLLIN do-epoll-add ] [ call-next-method ] 2bi ;

M: epoll-mx add-output-callback
    [ EPOLLOUT do-epoll-add ] [ call-next-method ] 2bi ;

M: epoll-mx remove-input-callbacks
    2dup reads>> key? [
        [
            2dup writes>> key?
            [ EPOLL_CTL_MOD EPOLLOUT EPOLLONESHOT bitor try-epoll-ctl ]
            [ EPOLLIN do-epoll-del ] if
        ] [ call-next-method ] 2bi
    ] [ 2drop f ] if ;

M: epoll-mx remove-output-callbacks
    2dup writes>> key? [
        [
            2dup reads>> key?
            [ EPOLL_CTL_MOD EPOLLIN EPOLLONESHOT bitor try-epoll-ctl ]
            [ EPOLLOUT do-epoll-del ] if
        ] [ call-next-method ] 2bi
    ] [ 2drop f ] if ;

: nanos>epoll-timeout ( nanos/f -- ms )
    [
        dup 0 <= [ drop 0 ] [ 999999 + 1000000 /i 0x7fffffff min ] if
    ] [ -1 ] if* ;

: wait-event ( mx nanos/f -- n )
    [ [ fd>> ] [ events>> ] bi dup length ] [ nanos>epoll-timeout ] bi*
    epoll_wait multiplexer-error ;

CONSTANT: epoll-error-mask $[ EPOLLERR EPOLLHUP bitor ]
CONSTANT: epoll-read-mask  $[ EPOLLIN EPOLLRDHUP bitor epoll-error-mask bitor ]
CONSTANT: epoll-write-mask $[ EPOLLOUT epoll-error-mask bitor ]

:: handle-event ( event mx -- )
    event data>> fd>> :> fd
    fd mx callbacks>> at [
        call( -- )
    ] [
        event events>> :> ev
        ev epoll-read-mask bitand zero? not :> wake-read?
        ev epoll-write-mask bitand zero? not :> wake-write?
        wake-read? [ fd mx input-available ] when
        wake-write? [ fd mx output-available ] when
        fd mx reads>> key? EPOLLIN 0 ?
        fd mx writes>> key? EPOLLOUT 0 ? bitor :> remaining
        remaining zero? [
            fd mx EPOLLIN EPOLLOUT bitor do-epoll-del
        ] [
            fd mx EPOLL_CTL_MOD remaining EPOLLONESHOT bitor try-epoll-ctl
        ] if
    ] if* ;

: handle-events ( mx n -- )
    [ dup events>> ] dip head-slice swap '[ _ handle-event ] each ;

M: epoll-mx wait-for-events
    swap dupd wait-event handle-events ;
