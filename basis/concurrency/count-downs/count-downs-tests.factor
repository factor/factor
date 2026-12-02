USING: concurrency.count-downs threads kernel tools.test accessors ;
IN: concurrency.count-downs.tests

{ } [ 0 <count-down> await ] unit-test

[ 1 <count-down> dup count-down count-down ] must-fail
[ 1.5 <count-down> ] [ invalid-count-down-count? ] must-fail-with
[ 0/0. <count-down> ] [ invalid-count-down-count? ] must-fail-with

! spawn-stage calling stop must not deadlock await
[
    1 <count-down> [ [ stop ] swap spawn-stage ] keep await
] [ error>> count-down-stage-stopped? ] must-fail-with

! count-down reaching 0 after a linked error must not throw promise-already-fulfilled
{ } [
    2 <count-down>
    [ "boom" swap promise>> send-linked-error ]
    [ [ count-down ] [ count-down ] bi ] bi
] unit-test

{ } [
    1 <count-down>
    3 <count-down>
    2dup [ await count-down ] 2curry "Master" spawn drop
    dup [ count-down ] curry "Slave" spawn drop
    dup [ count-down ] curry "Slave" spawn drop
    dup [ count-down ] curry "Slave" spawn drop
    drop await
] unit-test
