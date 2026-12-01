! Copyright (C) 2008 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.c-types alien.data combinators
destructors io.backend.unix libc kernel locals math math.bitwise sequences
specialized-arrays unix unix.ffi unix.kqueue unix.time assocs
io.backend.unix.multiplexers classes.struct literals ;
SPECIALIZED-ARRAY: kevent
IN: io.backend.unix.multiplexers.kqueue

TUPLE: kqueue-mx < mx events signals ;

! We read up to 256 events at a time. This is an arbitrary
! constant...
CONSTANT: max-events 256

: <kqueue-mx> ( -- mx )
    [
        kqueue-mx new-mx |dispose
            kqueue dup io-error
            dup F_SETFD FD_CLOEXEC [ fcntl ] unix-system-call drop >>fd
            H{ } clone >>signals
            max-events \ kevent <c-array> >>events
    ] with-destructors ;

M: kqueue-mx dispose* fd>> [ close-file ] when* ;

: make-kevent ( fd filter flags -- event )
    \ kevent new
        swap >>flags
        swap >>filter
        swap >>ident ;

: register-kevent ( kevent mx -- )
    ! The changelist has already been applied if kevent returns EINTR (#505).
    fd>> swap 1 f 0 f [ kevent-func ] unix-system-call-allow-eintr drop ;

: unregister-kevent ( kevent mx -- )
    fd>> swap 1 f 0 f kevent-func 0 < [
        errno {
            { EINTR [ ] }
            { ENOENT [ ] }
            { EBADF [ ] }
            [ (throw-errno) ]
        } case
    ] when ;

M:: kqueue-mx add-signal-callback ( quot signal mx -- supported? )
    mx signals>> [ ] [ H{ } clone dup mx signals<< ] if* :> callbacks
    signal callbacks key? [ ] [
        signal EVFILT_SIGNAL flags{ EV_ADD EV_CLEAR } make-kevent
        mx register-kevent
    ] if
    quot signal callbacks set-at t ;

: signal-available ( signal mx -- )
    signals>> at [ call( -- ) ] when* ;

M: kqueue-mx add-input-callback
    [
        [ EVFILT_READ flags{ EV_ADD EV_ONESHOT } make-kevent ] dip
        register-kevent
    ] [ call-next-method ] 2bi ;

M: kqueue-mx add-output-callback
    [
        [ EVFILT_WRITE flags{ EV_ADD EV_ONESHOT } make-kevent ] dip
        register-kevent
    ] [ call-next-method ] 2bi ;

M: kqueue-mx remove-input-callbacks
    2dup reads>> key? [
        [ call-next-method ] [
            [ EVFILT_READ EV_DELETE make-kevent ] dip
            unregister-kevent
        ] 2bi
    ] [ 2drop f ] if ;

M: kqueue-mx remove-output-callbacks
    2dup writes>> key? [
        [ call-next-method ] [
            [ EVFILT_WRITE EV_DELETE make-kevent ] dip
            unregister-kevent
        ] 2bi
    ] [ 2drop f ] if ;

: wait-kevent ( mx timespec -- n )
    [
        [ fd>> f 0 ]
        [ events>> dup length ] bi
    ] dip kevent-func multiplexer-error ;

: handle-kevent ( mx kevent -- )
    [ ident>> swap ] [ filter>> ] bi {
        { EVFILT_READ [ input-available ] }
        { EVFILT_WRITE [ output-available ] }
        { EVFILT_SIGNAL [ signal-available ] }
    } case ;

: handle-kevents ( mx n -- )
    [ dup events>> ] dip head-slice
    [ handle-kevent ] with each ;

M: kqueue-mx wait-for-events
    swap dup [ make-timespec ] when
    dupd wait-kevent handle-kevents ;
