USING: byte-arrays checksums checksums.crc32c grouping
io.encodings.binary io.streams.byte-array kernel math.parser
sequences tools.test ;

! RFC 3720 / iSCSI standard CRC-32C test vectors
{ B{ 0x00 0x00 0x00 0x00 } } [ "" crc32c checksum-bytes ] unit-test
{ B{ 0xe3 0x06 0x92 0x83 } } [ "123456789" crc32c checksum-bytes ] unit-test
{ B{ 0xe3 0x06 0x92 0x83 } } [ "123456789" >byte-array crc32c checksum-bytes ] unit-test
{ B{ 0x8a 0x91 0x36 0xaa } } [ 32 <byte-array> crc32c checksum-bytes ] unit-test
{ B{ 0x62 0xa8 0xab 0x43 } } [ 32 0xff <repetition> >byte-array crc32c checksum-bytes ] unit-test
{ B{ 0x46 0xdd 0x79 0x4e } } [ 32 <iota> >byte-array crc32c checksum-bytes ] unit-test
{ B{ 0x11 0x3f 0xdb 0x5c } } [ 32 <iota> reverse >byte-array crc32c checksum-bytes ] unit-test
{ B{ 0x22 0x62 0x04 0x04 } } [
    "The quick brown fox jumps over the lazy dog" >byte-array
    crc32c checksum-bytes
] unit-test

! Streaming chunked updates and idempotent get-checksum
{ B{ 0x22 0x62 0x04 0x04 } B{ 0x22 0x62 0x04 0x04 } } [
    crc32c [
        "The quick brown fox jumps over the lazy dog" >byte-array
        5 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ B{ 0xe3 0x06 0x92 0x83 } } [
    "123456789" >byte-array binary <byte-reader> crc32c checksum-stream
] unit-test
