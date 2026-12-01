USING: io.streams.duplex io io.streams.string
kernel continuations tools.test destructors accessors io.ports ;
IN: io.streams.duplex.tests

! Test duplex stream close behavior
TUPLE: closing-stream < disposable ;

: <closing-stream> ( -- stream ) closing-stream new-disposable ;

M: closing-stream dispose* drop ;

TUPLE: unclosable-stream ;

: <unclosable-stream> ( -- stream ) unclosable-stream new ;

M: unclosable-stream dispose
    "Can't close me!" throw ;

{ } [
    <closing-stream> <closing-stream> <duplex-stream>
    dup dispose dispose
] unit-test

{ t } [
    <unclosable-stream> <closing-stream> [
        <duplex-stream>
        [ dup dispose ] [ 2drop ] recover
    ] keep disposed>>
] unit-test

{ t } [
    <closing-stream> [ <unclosable-stream>
        <duplex-stream>
        [ dup dispose ] [ 2drop ] recover
    ] keep disposed>>
] unit-test

{ "Hey" } [
    "Hey\nThere" <string-reader> <string-writer> <duplex-stream>
    stream-readln
] unit-test

TUPLE: fake-handle-stream handle ;
M: fake-handle-stream underlying-handle handle>> ;

{ "same-handle" } [
    T{ fake-handle-stream { handle "same-handle" } }
    T{ fake-handle-stream { handle "same-handle" } }
    <duplex-stream> underlying-handle
] unit-test

[
    T{ fake-handle-stream { handle "in-handle" } }
    T{ fake-handle-stream { handle "out-handle" } }
    <duplex-stream> underlying-handle
] [ invalid-duplex-stream? ] must-fail-with
