! Copyright (C) 2004, 2008 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.data assocs bit-arrays destructors io.backend.unix
io.backend.unix.multiplexers kernel layouts math math.order
sequences unix.ffi unix.time ;
IN: io.backend.unix.multiplexers.select

TUPLE: select-mx < mx read-fdset write-fdset ;

M: select-mx dispose* drop ;

! Factor's bit-arrays are an array of bytes, macOS expects
! FD_SET to be an array of cells, so we have to account for
! byte order differences on big endian platforms
: munge ( i -- i' )
    little-endian? [
        cell 4 = 0b11000 0b111000 ? bitxor
    ] unless ; inline

: <select-mx> ( -- mx )
    select-mx new-mx
        FD_SETSIZE <bit-array> >>read-fdset
        FD_SETSIZE <bit-array> >>write-fdset ;

: check-select-fd ( fd -- )
    dup 0 >= [ FD_SETSIZE < ] [ drop f ] if
    [ "File descriptor out of FD_SETSIZE range for select()" throw ] unless ;

M: select-mx add-input-callback
    over check-select-fd call-next-method ;

M: select-mx add-output-callback
    over check-select-fd call-next-method ;

: clear-nth ( n seq -- ? )
    [ nth ] [ [ f ] 2dip set-nth ] 2bi ;

:: check-fd ( fd fdset mx quot -- )
    fd munge fdset clear-nth [ fd mx quot call ] when ; inline

: check-fdset ( fds fdset mx quot -- )
    [ check-fd ] 3curry each ; inline

: init-fdset ( fds fdset -- )
    dup clear-bits
    '[ t swap munge _ set-nth ] each ;

: read-fdset/tasks ( mx -- seq fdset )
    [ reads>> keys ] [ read-fdset>> ] bi ;

: write-fdset/tasks ( mx -- seq fdset )
    [ writes>> keys ] [ write-fdset>> ] bi ;

: max-fd ( assoc -- n )
    dup assoc-empty? [ drop 0 ] [ keys maximum ] if ;

: num-fds ( mx -- n )
    [ reads>> max-fd ] [ writes>> max-fd ] bi max 1 + ;

: init-fdsets ( mx -- nfds read write except )
    [ num-fds ]
    [ read-fdset/tasks [ init-fdset ] keep ]
    [ write-fdset/tasks [ init-fdset ] keep ] tri
    f ;

: nanos>select-timeval ( nanos/f -- timeval/f )
    [
        dup 0 <= [ drop 0 ] [ 999 + 1000 /i ] if make-timeval
    ] [ f ] if* ;

M:: select-mx wait-for-events ( nanos mx -- )
    mx init-fdsets nanos nanos>select-timeval select multiplexer-error 0 > [
        mx
        [ [ read-fdset/tasks ] keep [ input-available ] check-fdset ]
        [ [ write-fdset/tasks ] keep [ output-available ] check-fdset ]
        bi
    ] when ;
