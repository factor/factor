IN: io.buffers.tests
USING: accessors alien alien.data arrays byte-arrays combinators
destructors io.buffers kernel libc namespaces sequences strings
tools.test ;

: buffer-set ( string buffer -- )
    [ ptr>> swap >byte-array binary-object memcpy ]
    [ [ length ] dip buffer-reset ]
    2bi ;

: string>buffer ( string -- buffer )
    dup length <buffer> [ buffer-set ] keep ;

: buffer-read-all ( buffer -- byte-array )
    [ buffer@ ] [ buffer-length ] bi memory>byte-array ;

{ B{ } 65536 } [
    65536 <buffer>
    dup buffer-read-all
    over buffer-capacity
    rot dispose
] unit-test

{ "hello world" "" } [
    "hello world" string>buffer
    dup buffer-read-all >string
    0 pick buffer-reset
    over buffer-read-all >string
    rot dispose
] unit-test

{ "hello" } [
    "hello world" string>buffer
    5 over buffer-read >string swap dispose
] unit-test

{ 11 } [
    "hello world" string>buffer
    [ buffer-length ] keep dispose
] unit-test

{ "hello world" } [
    "hello" 1024 <buffer> [ buffer-set ] keep
    " world" >byte-array binary-object pick buffer-write
    dup buffer-read-all >string swap dispose
] unit-test

{ CHAR: e } [
    "hello" string>buffer
    1 over buffer-consume [ buffer-pop ] keep dispose
] unit-test

"hello world" string>buffer "b" set
{ "hello world" } [ 1000 "b" get buffer-read >string ] unit-test
"b" get dispose

100 <buffer> "b" set
[ 1000 "b" get buffer+ >string ] must-fail
"b" get dispose

"hello world" string>buffer "b" set
{ "hello" CHAR: \s } [ " " "b" get buffer-read-until [ >string ] dip ] unit-test
"b" get dispose

"hello world" string>buffer "b" set
{ "hello worl" CHAR: d } [ "d" "b" get buffer-read-until [ >string ] dip ] unit-test
"b" get dispose

"hello world" string>buffer "b" set
{ "hello world" f } [ "\n" "b" get buffer-read-until [ >string ] dip ] unit-test
"b" get dispose

{ 4 B{ 1 2 3 4 0 0 0 0 0 0 } } [
    10 <buffer>
    [ B{ 1 2 3 4 } binary-object rot buffer-write ]
    [ 10 <byte-array> [ 10 rot buffer-read-into ] keep ] bi
] unit-test

{ 4 { 1 2 3 4 f f f f f f } } [
    10 <buffer>
    [ B{ 1 2 3 4 } binary-object rot buffer-write ]
    [ 10 f <array> [ 10 rot buffer-read-into ] keep ] bi
] unit-test

! Issue #1207: buffer-find / buffer-read-until edge cases (0 / 1 / 2 / N seps, non-byte, NUL, empty)
{ f f f f } [
    "hello\nworld" string>buffer [
        {
            [ "" swap buffer-find ]
            [ B{ } swap buffer-find ]
            [ "\u{00010a}" swap buffer-find ]
            [ { -1 } swap buffer-find ]
        } cleave
    ] with-disposal
] unit-test

{ 5 0 2 4 f } [
    B{ 0 97 255 98 13 10 } dup length <buffer>
    [ [ binary-object ] dip buffer-write ] keep [
        {
            [ "\n" swap buffer-find ]
            [ B{ 0 } swap buffer-find ]
            [ B{ 255 } swap buffer-find ]
            [ "\r\n" swap buffer-find ]
            [ "xyz" swap buffer-find ]
        } cleave
    ] with-disposal
] unit-test

{ 4 5 f f } [
    B{ 0 97 0 98 10 13 } dup length <buffer>
    [ [ binary-object ] dip buffer-write ] keep [
        {
            [ "\r\n" swap buffer-find ]
            [ "\r\u{00010a}" swap buffer-find ]
            [ "\u{00010a}\u{00010d}" swap buffer-find ]
            [ "xyz" swap buffer-find ]
        } cleave
    ] with-disposal
] unit-test

{ f f f f } [
    16 <buffer> [
        {
            [ "" swap buffer-find ]
            [ "\n" swap buffer-find ]
            [ "\r\n" swap buffer-find ]
            [ " \t\r\n" swap buffer-find ]
        } cleave
    ] with-disposal
] unit-test

{ B{ } 10 B{ 97 } 10 B{ 98 99 } 13 B{ } 10 B{ 100 } f } [
    "\na\nbc\r\nd" string>buffer [
        {
            [ "\r\n" swap buffer-read-until ]
            [ "\r\n" swap buffer-read-until ]
            [ "\r\n" swap buffer-read-until ]
            [ "\r\n" swap buffer-read-until ]
            [ "\r\n" swap buffer-read-until ]
        } cleave
    ] with-disposal
] unit-test
