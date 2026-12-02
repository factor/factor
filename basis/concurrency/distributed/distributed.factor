! Copyright (C) 2005 Chris Double. All Rights Reserved.
! Copyright (C) 2018 Alexander Ilin.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs concurrency.locks continuations destructors
init io io.encodings.binary io.servers io.sockets io.streams.duplex
kernel locals math namespaces random sequences serialize serialize.private
threads ;
FROM: concurrency.messaging => send ;
IN: concurrency.distributed

<PRIVATE

: registered-remote-threads ( -- hash )
    \ registered-remote-threads get-global
    [ H{ } clone dup \ registered-remote-threads set-global ] unless* ;

: remote-thread-tokens ( -- hash )
    \ remote-thread-tokens get-global
    [ H{ } clone dup \ remote-thread-tokens set-global ] unless* ;

: thread-connections ( -- hash )
    \ thread-connections get-global
    [ H{ } clone dup \ thread-connections set-global ] unless* ;

: ?deserialize ( -- obj ? )
    V{ } clone deserialized [ deserialize* ] with-variable ;

: unique-thread-token ( -- token )
    [
        128 random-bits
        [ dup registered-remote-threads key? ] [ drop 128 random-bits ] while
    ] with-secure-random ;

: prune-dead-remote-threads ( -- )
    remote-thread-tokens [ drop thread-registered? not ] assoc-filter
    [
        registered-remote-threads delete-at
        remote-thread-tokens delete-at
    ] assoc-each ;

: ensure-thread-token ( thread -- token )
    dup remote-thread-tokens at [
        nip
    ] [
        remote-thread-tokens assoc-size 64 >= [ prune-dead-remote-threads ] when
        unique-thread-token
        2dup registered-remote-threads set-at
        [ swap remote-thread-tokens set-at ] keep
    ] if* ;

PRIVATE>

: register-remote-thread ( thread name -- )
    registered-remote-threads set-at ;

: unregister-remote-thread ( name -- )
    registered-remote-threads delete-at ;

: get-remote-thread ( name -- thread )
    dup registered-remote-threads at [
        dup thread-registered? [
            nip
        ] [
            drop unregister-remote-thread f
        ] if
    ] [
        drop f
    ] if* ;

SYMBOL: local-node

<PRIVATE

: node-address ( server -- addrspec )
    dup servers>> [ insecure>> ] [ nip first addr>> ] if-empty ;

: dispatch-node-message ( obj -- )
    dup array? [
        dup length 2 = [
            first2 get-remote-thread [ send ] [ drop ] if*
        ] [ drop ] if
    ] [ drop ] if ;

PRIVATE>

: handle-node-client ( -- )
    ?deserialize [
        dispatch-node-message handle-node-client
    ] [ drop ] if ;

: <node-server> ( addrspec -- threaded-server )
    binary <threaded-server>
        swap >>insecure
        1000 >>max-connections
        "concurrency.distributed" >>name
        [ handle-node-client ] >>handler ;

: stop-node ( -- )
    local-node get [
        dup server-running? [ stop-server ] [ drop ] if
    ] when*
    f local-node set ;

: start-node ( addrspec -- )
    local-node get [ dup server-running? [ stop-server ] [ drop ] if ] when*
    <node-server> start-server local-node set-global ;

TUPLE: remote-thread node id ;

C: <remote-thread> remote-thread

TUPLE: connection remote stream local lock ;

: <connection> ( remote stream local -- connection )
    <lock> connection boa ;

: disconnect ( remote-thread -- )
    thread-connections delete-at*
    [ stream>> dispose ] [ drop ] if ;

: connect ( remote-thread -- )
    dup disconnect
    [ node>> dup binary <client> <connection> ]
    [ thread-connections set-at ] bi ;

:: with-connection ( remote-thread quot -- )
    remote-thread node>> dup binary <client> <connection> :> conn
    remote-thread thread-connections at :> prev
    conn remote-thread thread-connections set-at
    [
        quot call
    ] [
        remote-thread thread-connections at conn eq? [
            prev [
                prev remote-thread thread-connections set-at
            ] [
                remote-thread thread-connections delete-at
            ] if
        ] when
        conn stream>> dispose
    ] finally ; inline

: send-remote-message ( message node -- )
    binary [ serialize ] with-client ;

: send-to-connection ( message connection -- )
    dup lock>> [
        stream>> [ serialize flush ] with-stream*
    ] with-lock ;

M:: remote-thread send ( message remote-thread -- )
    message remote-thread id>> 2array :> payload
    remote-thread thread-connections at :> conn
    conn [
        [ payload conn send-to-connection ] [
            remote-thread thread-connections at conn eq? [
                remote-thread thread-connections delete-at
            ] when
            conn stream>> dispose
            rethrow
        ] recover
    ] [
        payload remote-thread node>> send-remote-message
    ] if ;

ERROR: no-local-node ;

M: thread (serialize)
    local-node get [ no-local-node ] unless* node-address
    swap ensure-thread-token <remote-thread> (serialize) ;

STARTUP-HOOK: [
    H{ } clone \ registered-remote-threads set-global
    H{ } clone \ remote-thread-tokens set-global
    H{ } clone \ thread-connections set-global
    f local-node set-global
]
