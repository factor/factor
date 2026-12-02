USING: arrays byte-arrays checksums checksums.siphash grouping
io.encodings.binary io.streams.byte-array kernel sequences
tools.test ;
IN: checksums.siphash.tests

CONSTANT: siphash-test-key B{ 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 }

! Official Aumasson/Bernstein SipHash-2-4 test vectors
{ 0x726fdb47dd0e0e31 } [ 0 <iota> >byte-array siphash-test-key <siphash-2-4> checksum-bytes ] unit-test
{ 0x74f839c593dc67fd } [ 1 <iota> >byte-array siphash-test-key <siphash-2-4> checksum-bytes ] unit-test
{ 0xab0200f58b01d137 } [ 7 <iota> >byte-array siphash-test-key <siphash-2-4> checksum-bytes ] unit-test
{ 0x93f5f5799a932462 } [ 8 <iota> >byte-array siphash-test-key <siphash-2-4> checksum-bytes ] unit-test
{ 0xa129ca6149be45e5 } [ 15 <iota> >byte-array siphash-test-key <siphash-2-4> checksum-bytes ] unit-test
{ 0x3f2acc7f57c29bdb } [ 16 <iota> >byte-array siphash-test-key <siphash-2-4> checksum-bytes ] unit-test
{ 0x958a324ceb064572 } [ 63 <iota> >byte-array siphash-test-key <siphash-2-4> checksum-bytes ] unit-test

! Official SipHash-1-3 test vectors
{ 0xabac0158050fc4dc } [ 0 <iota> >byte-array siphash-test-key <siphash-1-3> checksum-bytes ] unit-test
{ 0xc9f49bf37d57ca93 } [ 1 <iota> >byte-array siphash-test-key <siphash-1-3> checksum-bytes ] unit-test
{ 0xd3927d989bb11140 } [ 7 <iota> >byte-array siphash-test-key <siphash-1-3> checksum-bytes ] unit-test
{ 0x369095118d299a8e } [ 8 <iota> >byte-array siphash-test-key <siphash-1-3> checksum-bytes ] unit-test
{ 0xd320d86d2a519956 } [ 15 <iota> >byte-array siphash-test-key <siphash-1-3> checksum-bytes ] unit-test
{ 0xcc4fdd1a7d908b66 } [ 16 <iota> >byte-array siphash-test-key <siphash-1-3> checksum-bytes ] unit-test
{ 0x9d199062b7bbb3a8 } [ 63 <iota> >byte-array siphash-test-key <siphash-1-3> checksum-bytes ] unit-test

! Streaming chunked updates, idempotent get-checksum, and checksum-stream
{ 0x958a324ceb064572 0x958a324ceb064572 } [
    siphash-test-key <siphash-2-4> [
        63 <iota> >byte-array 5 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ 0xa129ca6149be45e5 } [
    15 <iota> >byte-array binary <byte-reader>
    siphash-test-key <siphash-2-4> checksum-stream
] unit-test

! Non-byte-array input parity
{ 0xa129ca6149be45e5 } [
    15 <iota> >array siphash-test-key <siphash-2-4> checksum-bytes
] unit-test
