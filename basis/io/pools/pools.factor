! Copyright (C) 2008 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien continuations destructors io.sockets
kernel math namespaces sequences ;
IN: io.pools

TUPLE: pool < disposable connections expired max-idle ;

: check-pool ( pool -- )
    check-disposed
    dup expired>> expired? [
        31337 <alien> >>expired
        connections>> delete-all
    ] [ drop ] if ;

: <pool> ( class -- pool )
    new-disposable V{ } clone
        >>connections
        dup check-pool ; inline

M: pool dispose*
    connections>> [ dispose-each ] [ delete-all ] bi ;

: with-pool ( pool quot -- )
    [ pool swap with-variable ] curry with-disposal ; inline

TUPLE: return-connection-state conn pool ;

: return-connection ( conn pool -- )
    2dup [ disposed>> ] bi@ or [
        drop dispose
    ] [
        dup check-pool
        dup max-idle>> [ over connections>> length <= ] [ f ] if*
        [ drop dispose ] [ connections>> push ] if
    ] if ;

GENERIC: make-connection ( pool -- conn )

: new-connection ( pool -- )
    dup check-pool [ make-connection ] keep return-connection ;

: acquire-connection ( pool -- conn )
    dup check-pool
    dup connections>> empty?
    [ make-connection ] [ connections>> pop ] if ;

: (with-pooled-connection) ( conn pool quot -- )
    [ nip call ] [ drop return-connection ] 3bi ; inline

: with-pooled-connection ( pool quot -- )
    [ [ acquire-connection ] keep ] dip
    [ (with-pooled-connection) ] [ ] [ 2drop dispose ] cleanup ; inline

M: return-connection-state dispose
    [ conn>> ] [ pool>> ] bi return-connection ;

: return-connection-later ( db pool -- )
    \ return-connection-state boa &dispose drop ;

TUPLE: datagram-pool < pool addrspec ;

: <datagram-pool> ( addrspec -- pool )
    datagram-pool <pool> swap >>addrspec ;

M: datagram-pool make-connection addrspec>> <datagram> ;
