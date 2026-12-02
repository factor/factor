USING: byte-arrays checksums checksums.fletcher grouping
io.encodings.binary io.streams.byte-array kernel sequences
tools.test ;

! Empty inputs
{ 0 } [ "" fletcher-16 checksum-bytes ] unit-test
{ 0 } [ "" fletcher-32 checksum-bytes ] unit-test
{ 0 } [ "" fletcher-64 checksum-bytes ] unit-test

! Standard Wikipedia Fletcher-16 / Fletcher-32 / Fletcher-64 vectors
{ 0xc8f0 } [ "abcde" fletcher-16 checksum-bytes ] unit-test
{ 0x2057 } [ "abcdef" fletcher-16 checksum-bytes ] unit-test
{ 0x0627 } [ "abcdefgh" fletcher-16 checksum-bytes ] unit-test

{ 0xf04fc729 } [ "abcde" fletcher-32 checksum-bytes ] unit-test
{ 0x56502d2a } [ "abcdef" fletcher-32 checksum-bytes ] unit-test
{ 0xebe19591 } [ "abcdefgh" fletcher-32 checksum-bytes ] unit-test

{ 0xc8c6c527646362c6 } [ "abcde" fletcher-64 checksum-bytes ] unit-test
{ 0xc8c72b276463c8c6 } [ "abcdef" fletcher-64 checksum-bytes ] unit-test
{ 0x312e2b28cccac8c6 } [ "abcdefgh" fletcher-64 checksum-bytes ] unit-test

! Right-zero-padding: "abcde" must NOT collide with "abcd\0e"
{ f } [
    "abcde" fletcher-32 checksum-bytes
    "abcd\0e" fletcher-32 checksum-bytes =
] unit-test
{ 0x54eb2bc5 } [ "abcd\0e" fletcher-32 checksum-bytes ] unit-test
{ 0xc8c729c26463c761 } [ "abcd\0e" fletcher-64 checksum-bytes ] unit-test

! Streaming across odd/partial word boundaries + idempotent get-checksum
{ 0xf04fc729 0xf04fc729 } [
    fletcher-32 [
        "abcde" 1 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ 0xc8c6c527646362c6 0xc8c6c527646362c6 } [
    fletcher-64 [
        "abcde" 3 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ 0xf04fc729 } [
    "abcde" >byte-array binary <byte-reader> fletcher-32 checksum-stream
] unit-test
