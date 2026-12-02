! Copyright (C) 2005, 2010 Chris Double, Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors concurrency.conditions continuations deques
destructors dlists kernel sequences threads typed vocabs.loader ;
IN: concurrency.mailboxes

TUPLE: mailbox { threads dlist } { data dlist } ;

: <mailbox> ( -- mailbox )
    mailbox new
        <dlist> >>threads
        <dlist> >>data ; inline

TYPED: mailbox-empty? ( mailbox: mailbox -- bool )
    data>> deque-empty? ; inline

GENERIC: mailbox-put ( obj mailbox -- )

<PRIVATE

TYPED: (mailbox-put) ( obj mailbox: mailbox -- )
    [ data>> push-front ]
    [ threads>> notify-all ] bi ;

PRIVATE>

M: mailbox mailbox-put (mailbox-put) yield ;

: wait-for-mailbox ( mailbox timeout -- )
    [ threads>> ] dip "mailbox" wait ; inline

:: block-unless-pred ( ... mailbox timeout pred: ( ... message -- ... ? ) -- ... )
    timeout >deadline :> deadline
    mailbox data>> pred dlist-any? [
        mailbox deadline wait-for-mailbox
        mailbox deadline pred block-unless-pred
    ] unless ; inline recursive

TYPED: block-if-empty ( mailbox: mailbox timeout -- mailbox )
    over data>> deque-empty? [
        >deadline
        [ over data>> deque-empty? ]
        [ 2dup wait-for-mailbox ] while
    ] when drop ;

TYPED: mailbox-peek ( mailbox: mailbox -- obj )
    data>> peek-back ;

TYPED: mailbox-get-timeout ( mailbox: mailbox timeout -- obj )
    block-if-empty data>> pop-back ;

: mailbox-get ( mailbox -- obj )
    f mailbox-get-timeout ; inline

: mailbox-get-all-timeout ( mailbox timeout -- seq )
    block-if-empty data>> [ ] collector [ slurp-deque ] dip ;

: mailbox-get-all ( mailbox -- seq )
    f mailbox-get-all-timeout ;

: while-mailbox-empty ( mailbox quot -- )
    [ '[ _ mailbox-empty? ] ] dip while ; inline

<PRIVATE

:: (mailbox-get-timeout?) ( ... mailbox deadline pred: ( ... message -- ... ? ) -- ... obj )
    mailbox data>> pred delete-node-if-back* [
        drop
        mailbox deadline wait-for-mailbox
        mailbox deadline pred (mailbox-get-timeout?)
    ] unless ; inline recursive

PRIVATE>

: mailbox-get-timeout? ( ... mailbox timeout pred: ( ... message -- ... ? ) -- ... obj )
    [ >deadline ] dip (mailbox-get-timeout?) ; inline

: mailbox-get? ( mailbox pred -- obj )
    f swap mailbox-get-timeout? ; inline

<PRIVATE

: (wait-for-close-timeout) ( mailbox deadline -- )
    '[
        _ 2dup wait-for-mailbox (wait-for-close-timeout)
    ] unless-disposed ;

PRIVATE>

: wait-for-close-timeout ( mailbox timeout -- )
    >deadline (wait-for-close-timeout) ;

: wait-for-close ( mailbox -- )
    f wait-for-close-timeout ;

M: mailbox send-linked-error (mailbox-put) ;
