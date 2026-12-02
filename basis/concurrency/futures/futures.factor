! Copyright (C) 2005, 2008 Chris Double, Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors boxes concurrency.promises
concurrency.promises.private kernel threads ;
IN: concurrency.futures

ERROR: future-stopped thread ;

<PRIVATE

: future-exit-handler ( promise -- quot )
    '[
        _ dup promise-fulfilled? [ drop ] [
            self \ future-stopped boa self <linked-error>
            swap send-linked-error
        ] if
    ] ;

PRIVATE>

: future ( quot -- future )
    <promise> [
        [ '[ @ _ (fulfill) ] "Future" ] keep
        [ <linked-thread> ] keep future-exit-handler >>exit-handler
        (spawn)
    ] keep ; inline

: ?future-timeout ( future timeout -- value )
    ?promise-timeout ?linked ;

: ?future ( future -- value )
    ?promise ?linked ;
