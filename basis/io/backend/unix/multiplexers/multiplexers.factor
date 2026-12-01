! Copyright (C) 2008 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs destructors kernel locals sequences threads
vectors ;
IN: io.backend.unix.multiplexers

TUPLE: mx < disposable fd reads writes ;

: new-mx ( class -- obj )
    new-disposable
        H{ } clone >>reads
        H{ } clone >>writes ; inline

<PRIVATE

:: add-callback ( thread fd assoc -- )
    fd assoc at* [
        dup vector? [
            thread swap push
        ] [
            thread 2array >vector fd assoc set-at
        ] if
    ] [
        drop thread fd assoc set-at
    ] if ;

: remove-callbacks ( fd assoc -- callbacks )
    delete-at* [
        dup vector? [ 1array ] unless
    ] [ drop f ] if ;

: resume-callbacks ( fd assoc -- )
    delete-at* [
        dup vector? [ [ resume ] each ] [ resume ] if
    ] [ drop ] if ;

PRIVATE>

GENERIC: add-input-callback ( thread fd mx -- )

M: mx add-input-callback reads>> add-callback ;

GENERIC: add-output-callback ( thread fd mx -- )

M: mx add-output-callback writes>> add-callback ;

GENERIC: remove-input-callbacks ( fd mx -- callbacks )

M: mx remove-input-callbacks reads>> remove-callbacks ;

GENERIC: remove-output-callbacks ( fd mx -- callbacks )

M: mx remove-output-callbacks writes>> remove-callbacks ;

GENERIC: wait-for-events ( nanos mx -- )

! Optional persistent signal notifications; unsupported backends can poll.
GENERIC: add-signal-callback ( quot signal mx -- supported? )
M: object add-signal-callback 3drop f ;

: input-available ( fd mx -- )
    reads>> resume-callbacks ;

: output-available ( fd mx -- )
    writes>> resume-callbacks ;
