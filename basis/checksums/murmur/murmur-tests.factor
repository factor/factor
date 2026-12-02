USING: byte-arrays checksums checksums.murmur io.encodings.binary
io.streams.byte-array kernel math sequences tools.test ;

{ 0 } [ "" >byte-array 0 <murmur3-32> checksum-bytes ] unit-test
{ 2613040991 } [ "ab" >byte-array 0 <murmur3-32> checksum-bytes ] unit-test
{ 776992547 } [
    "The quick brown fox jumps over the lazy dog" >byte-array
    0 <murmur3-32> checksum-bytes
] unit-test
{ 455139366 } [ "asdf" >byte-array 0 <murmur3-32> checksum-bytes ] unit-test
{ 417250299 } [ "asdf" >byte-array 156 <murmur3-32> checksum-bytes ] unit-test
{ 3902511862 } [ "abcde" >byte-array 0 <murmur3-32> checksum-bytes ] unit-test
{ 2517562459 } [ "abcde" >byte-array 156 <murmur3-32> checksum-bytes ] unit-test
{ 2444432334 } [ "12345678" >byte-array 0 <murmur3-32> checksum-bytes ] unit-test
{ 2584512840 } [ "12345678" >byte-array 156 <murmur3-32> checksum-bytes ] unit-test
{ 3560398725 } [ "hello, world!!!" >byte-array 156 <murmur3-32> checksum-bytes ] unit-test

! Official MurmurHash3_x86_32 vectors for prefixes of "1234567890" with seed 156
{
    {
        3903553677
        3120384252
        3195081144
        690618735
        500661690
        2764333444
        1499332074
        208596774
        2584512840
        3803370487
        2636702549
    }
} [
    "1234567890" [ length 1 + ] keep 156 <murmur3-32>
    '[ _ swap head _ checksum-bytes ] map-integers
] unit-test

{ t } [
    "1234567890" dup >byte-array [
        [ length 1 + ] keep 156 <murmur3-32>
        '[ _ swap head _ checksum-bytes ] map-integers
    ] bi@ =
] unit-test

{ 776992547 } [
    "The quick brown fox jumps over the lazy dog" >byte-array
    binary <byte-reader> 0 <murmur3-32> checksum-stream
] unit-test
