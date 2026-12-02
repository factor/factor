USING: byte-arrays checksums checksums.superfast fry
io.encodings.binary io.streams.byte-array kernel math sequences
tools.test ;

{
    {
        0
        4064760690
        2484602674
        1021960881
        3514307704
        762925594
        95280079
        516333699
        1761749771
        3841726064
        2549850032
    }
} [
    "1234567890" [ length 1 + ] keep 0 <superfast>
    '[ _ swap head _ checksum-bytes ] map-integers
] unit-test

{ t } [
    "1234567890" dup >byte-array [
        [ length 1 + ] keep 0 <superfast>
        '[ _ swap head _ checksum-bytes ] map-integers
    ] bi@ =
] unit-test

! 32-bit wraparound in avalanche (previously returned 33-bit 0x1009e1373)
{ 10365811 } [ "/" 0 <superfast> checksum-bytes ] unit-test

! High-bit byte in 4-byte chunk: byte-array must match array
{ 433380405 } [ B{ 0 0 0 0x80 } 0 <superfast> checksum-bytes ] unit-test
{ 433380405 } [ { 0 0 0 0x80 } 0 <superfast> checksum-bytes ] unit-test

! Signed tail bytes (cases 1 and 3 per Paul Hsieh's reference)
{ 3873225314 } [ B{ 0x80 } 0 <superfast> checksum-bytes ] unit-test
{ 797965847 } [ B{ 0 0 0x80 } 0 <superfast> checksum-bytes ] unit-test

! checksum mixin conformance
{ t } [ 0 <superfast> checksum? ] unit-test
{ 10365811 } [
    B{ 47 } binary <byte-reader> 0 <superfast> checksum-stream
] unit-test
{ 2549850032 } [
    0 <superfast> [
        "12345" add-checksum-bytes
        "67890" add-checksum-bytes
        get-checksum
    ] with-checksum-state
] unit-test
