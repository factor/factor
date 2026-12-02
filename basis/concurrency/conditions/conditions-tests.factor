USING: tools.test kernel concurrency.conditions dlists threads
deques sequences vectors calendar math ;

{ V{ "leftover" } } [
    "leftover" 1dlist dup
    [ ] "foo" <thread> over push-back
    notify-1
    dlist>sequence
] unit-test

{ } [ <dlist> notify-all ] unit-test

{ V{ } } [
    <dlist> dup
    [ ] "foo" <thread> over push-back
    [ ] "bar" <thread> over push-back
    notify-all
    dlist>sequence
] unit-test

! Zero/negative timeout fails immediately without leaking into queue
{ t } [
    <dlist> [
        [ 0 "test" wait ] curry [ timed-out-error? ] must-fail-with
    ] keep deque-empty?
] unit-test

{ t } [
    <dlist> [
        [ -1 seconds "test" wait ] curry [ timed-out-error? ] must-fail-with
    ] keep deque-empty?
] unit-test

! Invalid timeout throws before pushing onto queue
{ t } [
    <dlist> [
        [ "not-a-timeout" "test" wait ] curry must-fail
    ] keep deque-empty?
] unit-test

! notify-all wakes waiters in FIFO order
{ V{ 1 2 3 } } [
    V{ } clone
    <dlist>
    3 [
        1 + 2over [
            f "fifo" wait push
        ] 3curry "Waiter" spawn drop
    ] each-integer
    yield
    notify-all
    yield yield
] unit-test
