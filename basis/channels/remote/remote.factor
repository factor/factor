! Copyright (C) 2007 Chris Double. All Rights Reserved.
! See https://factorcode.org/license.txt for BSD license.
!
! Remote Channels
USING: accessors assocs channels concurrency.distributed
concurrency.messaging continuations init kernel match namespaces random
threads ;
IN: channels.remote

<PRIVATE

: remote-channels ( -- hash )
    \ remote-channels get-global ;

: unique-channel-id ( -- id )
    [
        128 random-bits
        [ dup remote-channels key? ] [ drop 128 random-bits ] while
    ] with-secure-random ;

PRIVATE>

: publish ( channel -- id )
    unique-channel-id dup [ remote-channels set-at ] dip ;

: get-channel ( id -- channel )
    remote-channels at ;

: unpublish ( id -- )
    remote-channels delete-at ;

ERROR: no-channel-error id ;

<PRIVATE

MATCH-VARS: ?from ?tag ?id ?value ;

TUPLE: to-message id value ;
TUPLE: from-message id ;
TUPLE: remote-channel-reply value error ;

: handle-channel-request ( sync -- )
    [
        dup data>> {
            { T{ to-message f ?id ?value } [
                ?id get-channel [
                    ?value swap to f f remote-channel-reply boa
                ] [
                    f ?id \ no-channel-error boa remote-channel-reply boa
                ] if*
            ] }
            { T{ from-message f ?id } [
                ?id get-channel [
                    from f remote-channel-reply boa
                ] [
                    f ?id \ no-channel-error boa remote-channel-reply boa
                ] if*
            ] }
            [ drop f f remote-channel-reply boa ]
        } match-cond
        swap reply-synchronous
    ] [ 2drop ] recover ;

: channel-thread ( -- )
    [
        receive dup synchronous? [
            [ handle-channel-request ] curry "Remote channel request" spawn drop
        ] [ drop ] if
    ] [ drop ] recover ;

: start-channel-node ( -- )
    "remote-channels" get-remote-thread dup [ thread-registered? ] when [
        [ [ channel-thread t ] loop ] "Remote channels" <thread>
            [ "remote-channels" unregister-remote-thread ] >>exit-handler
        [ (spawn) ] keep
        "remote-channels" register-remote-thread
    ] unless ;

PRIVATE>

TUPLE: remote-channel node id ;

C: <remote-channel> remote-channel

<PRIVATE

: send-message ( message remote-channel -- value )
    node>> "remote-channels" <remote-thread>
    send-synchronous
    dup remote-channel-reply? [
        dup error>> [ rethrow ] [ value>> ] if*
    ] when ;

PRIVATE>

M: remote-channel to
    [ id>> swap to-message boa ] keep send-message drop ;

M: remote-channel from
    [ id>> from-message boa ] keep send-message ;

STARTUP-HOOK: [
    H{ } clone \ remote-channels set-global
    start-channel-node
]
