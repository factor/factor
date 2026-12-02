USING: byte-arrays checksums checksums.xxhash grouping
io.encodings.binary io.streams.byte-array kernel math sequences
strings tools.test ;

! XXH32 tests (short, >= 16 bytes, multi-stripe, streaming, byte-array)
{ 0x02cc5d05 } [ "" 0 <xxhash> checksum-bytes ] unit-test
{ 1584409650 } [ "asdf" 0 <xxhash> checksum-bytes ] unit-test
{ 4257502458 } [ "Hello World!" 12345 <xxhash> checksum-bytes ] unit-test
{ 1584409650 } [ "asdf" >byte-array 0 <xxhash> checksum-bytes ] unit-test
{ 4257502458 } [ "Hello World!" >byte-array 12345 <xxhash> checksum-bytes ] unit-test
{ 0xc2c45b69 } [ "0123456789abcdef" 0 <xxhash> checksum-bytes ] unit-test
{ 0xeb888d30 } [ "0123456789abcdef0123456789abcdef" >byte-array 0 <xxhash> checksum-bytes ] unit-test

! XXH32 streaming + idempotent get-checksum
{ 0xeb888d30 0xeb888d30 } [
    0 <xxhash> [
        "0123456789abcdef0123456789abcdef" 3 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

! XXH64 tests (short, >= 32 bytes, streaming)
{ 0xef46db3751d8e999 } [ "" 0 <xxhash-64> checksum-bytes ] unit-test
{ 0x415872f599cea71e } [ "asdf" 0 <xxhash-64> checksum-bytes ] unit-test
{ 0x5fa5a801651775aa } [ "Hello World!" 12345 <xxhash-64> checksum-bytes ] unit-test
{ 0x642a94958e71e6c5 } [ "0123456789abcdef0123456789abcdef" 0 <xxhash-64> checksum-bytes ] unit-test
{ 0x642a94958e71e6c5 0x642a94958e71e6c5 } [
    0 <xxhash-64> [
        "0123456789abcdef0123456789abcdef" 5 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

! XXH3-64 tests (all length tiers: 0, 1..3, 4..8, 9..16, 17..128, 129..240, >240, >1024, seeded)
{ 0x2d06800538d394c2 } [ "" 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0xe6c632b61e964e1f } [ "a" 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0x78af5f94892f3950 } [ "abc" 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0xda87bd32d3c47db6 } [ "abcdef" 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0xd447b1ea40e6988b } [ "hello world" 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0xce7d19a5418fb365 } [ "The quick brown fox jumps over the lazy dog" 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0xac2bd404bce6c995 } [ 200 CHAR: a <string> 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0xc1d17581d8eb7e21 } [ 300 CHAR: a <string> 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0x8ab047df625b513e } [ 1200 CHAR: a <string> 0 <xxhash3-64> checksum-bytes ] unit-test
{ 0x35c34c07c21bbac1 } [ 1200 CHAR: a <string> 42 <xxhash3-64> checksum-bytes ] unit-test

! XXH3-128 tests (all length tiers)
{ 0x99aa06d3014798d86001c324468d497f } [ "" 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0xa96faf705af16834e6c632b61e964e1f } [ "a" 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0x06b05ab6733a618578af5f94892f3950 } [ "abc" 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0x389197a55db2b2e4da35a6714d34f8a2 } [ "abcdef" 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0xdf8d09e93f874900a99b8775cc15b6c7 } [ "hello world" 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0xddd650205ca3e7fa24a1cc2e3a8a7651 } [ "The quick brown fox jumps over the lazy dog" 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0xcffe968d25cc79dac8654f5c46034008 } [ 200 CHAR: a <string> 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0x5e563f2cb28d2005c1d17581d8eb7e21 } [ 300 CHAR: a <string> 0 <xxhash3-128> checksum-bytes ] unit-test
{ 0xa4edb9cd2b5315e98ab047df625b513e } [ 1200 CHAR: a <string> 0 <xxhash3-128> checksum-bytes ] unit-test

! stream check
{ 0xd447b1ea40e6988b } [
    "hello world" >byte-array binary <byte-reader> 0 <xxhash3-64> checksum-stream
] unit-test
