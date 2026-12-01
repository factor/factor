USING: arrays io io.encodings.string io.encodings.utf8
io.streams.byte-array kernel sequences strings tools.test words ;
IN: io.encodings.utf8.tests

: decode-utf8-w/stream ( array -- newarray )
    utf8 decode >array ;

: encode-utf8-w/stream ( array -- newarray )
    >string utf8 encode >array ;

{ { CHAR: replacement-character } } [ { 0b11110,101 0b10,111111 0b10,000000 0b11111111 } decode-utf8-w/stream ] unit-test

{ "x" } [ "x" decode-utf8-w/stream >string ] unit-test

{ { 0b11111000000 } } [ { 0b110,11111 0b10,000000 } decode-utf8-w/stream >array ] unit-test

{ { CHAR: replacement-character } } [ { 0b10000000 } decode-utf8-w/stream ] unit-test

{ { 0b1111000000111111 } } [ { 0b1110,1111 0b10,000000 0b10,111111 } decode-utf8-w/stream >array ] unit-test

{ { 0b11110,101 0b10,111111 0b10,000000 0b10,111111 0b1110,1111 0b10,000000 0b10,111111 0b110,11111 0b10,000000 CHAR: x } }
[ { 0b101111111000000111111 0b1111000000111111 0b11111000000 CHAR: x } encode-utf8-w/stream ] unit-test

{ 3 } [ 1 "日本語" >utf8-index ] unit-test
{ 3 } [ 9 "日本語" utf8-index> ] unit-test

{ 3 } [ 2 "lápis" >utf8-index ] unit-test

{ V{ } } [ 100000 <iota> [ [ code-point-length ] [ 1string utf8 encode length ] bi = ] reject ] unit-test

{ { CHAR: replacement-character } } [ { 0b110,00000 0b10,000000 } decode-utf8-w/stream ] unit-test
{ { CHAR: replacement-character } } [ { 0b110,00001 0b10,111111 } decode-utf8-w/stream ] unit-test
{ { 0x80 } } [ { 0b110,00010 0b10,000000 } decode-utf8-w/stream ] unit-test

{ { CHAR: replacement-character } } [ { 0b1110,0000 0b10,000000 0b10,000000 } decode-utf8-w/stream ] unit-test
{ { CHAR: replacement-character } } [ { 0b1110,0000 0b10,011111 0b10,111111 } decode-utf8-w/stream ] unit-test
{ { 0x800 } } [ { 0b1110,0000 0b10,100000 0b10,000000 } decode-utf8-w/stream ] unit-test

{ { CHAR: replacement-character } } [ { 0b11110,000 0b10,000000 0b10,000000 0b10,000000 } decode-utf8-w/stream ] unit-test
{ { CHAR: replacement-character } } [ { 0b11110,000 0b10,001111 0b10,111111 0b10,111111 } decode-utf8-w/stream ] unit-test
{ { CHAR: replacement-character } } [ { 0b11110,100 0b10,010000 0b10,000000 0b10,000000 } decode-utf8-w/stream ] unit-test
{ { 0x10000 } } [ { 0b11110,000 0b10,010000 0b10,000000 0b10,000000 } decode-utf8-w/stream ] unit-test
{ { 0x10FFFF } } [ { 0b11110,100 0b10,001111 0b10,111111 0b10,111111 } decode-utf8-w/stream ] unit-test

! test BOM skipping

{ "abc" } [
    B{ 0xef 0xbb 0xbf 0x61 0x62 0x63 } utf8-bom [ readln ] with-byte-reader
] unit-test

{ "abc" } [
    B{ 0x61 0x62 0x63 } utf8-bom [ readln ] with-byte-reader
] unit-test

! Guard tests for core/io/encodings/utf8 fixes when running against an older boot image.
"utf8-bytes>string" "io.encodings.utf8.private" lookup-word [
    ! Invalid continuation sequences must not produce code points > 0x10FFFF
    { { CHAR: replacement-character CHAR: B } } [
        { 0xE0 0x41 0x42 } decode-utf8-w/stream
    ] unit-test

    { { CHAR: replacement-character CHAR: B CHAR: C } } [
        { 0xF0 0x41 0x42 0x43 } decode-utf8-w/stream
    ] unit-test

    ! UTF-16 surrogates (U+D800..U+DFFF) must decode to replacement-char
    { { CHAR: replacement-character } } [
        { 0xED 0xA0 0x80 } decode-utf8-w/stream
    ] unit-test

    { { CHAR: replacement-character } } [
        { 0xED 0xBF 0xBF } decode-utf8-w/stream
    ] unit-test

    { { CHAR: replacement-character CHAR: replacement-character } } [
        B{ 0xED 0xA0 0x80 0xED 0xBF 0xBF } utf8 decode >array
    ] unit-test

    ! Reusing a utf8-bom encoding instance must not leak bom? state
    { "abc" "def" } [
        utf8-bom
        [ B{ 0xef 0xbb 0xbf 0x61 0x62 0x63 } swap [ readln ] with-byte-reader ]
        [ B{ 0xef 0xbb 0xbf 0x64 0x65 0x66 } swap [ readln ] with-byte-reader ] bi
    ] unit-test
] when

! Bulk UTF-8 decode-contents and decode-until parity (ASCII, mixed, empty)
{ "" } [ B{ } utf8 [ read-contents ] with-byte-reader ] unit-test
{ "hello world" } [ B{ 104 101 108 108 111 32 119 111 114 108 100 } utf8 [ read-contents ] with-byte-reader ] unit-test
{ "a日本語b" } [ "a日本語b" utf8 encode utf8 [ read-contents ] with-byte-reader ] unit-test
{ { "a日本語" "lápis" "xyz" } } [
    "a日本語\r\nlápis\nxyz" utf8 encode utf8 [ read-lines ] with-byte-reader
] unit-test
