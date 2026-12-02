! Copyright (C) 2005 Chris Double. All Rights Reserved.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs channels channels.remote channels.remote.private
concurrency.distributed concurrency.futures continuations io.sockets kernel
locals namespaces sequences threads tools.test ;

{ t } [
    remote-channels assoc?
] unit-test

{ t f } [
    <channel> publish [
        get-channel channel?
    ] keep
    [ unpublish ] keep
    get-channel
] unit-test

! Two remote clients sending and receiving on the same published channel must not deadlock
{ "hello-remote" } [
    local-node get
    "127.0.0.1" 0 <inet4> start-node
    local-node get swap local-node set-global
    local-node [
        [
            local-node get servers>> first addr>>
            <channel> publish [| addr id |
                [
                    addr id <remote-channel> :> rc
                    [ "hello-remote" rc to t ] future :> sender
                    rc from
                    sender ?future drop
                ] [ id unpublish ] finally
            ] call
        ] [ stop-node ] finally
    ] with-variable
] unit-test
