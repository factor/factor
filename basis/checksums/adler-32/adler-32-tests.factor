USING: byte-arrays checksums checksums.adler-32 grouping
io.encodings.binary io.streams.byte-array kernel sequences
strings tools.test ;

! Empty input (RFC 1950: s1 = 1, s2 = 0 => 1)
{ 1 } [ "" adler-32 checksum-bytes ] unit-test
{ 1 } [ B{ } adler-32 checksum-bytes ] unit-test
{ 1 } [ adler-32 [ get-checksum ] with-checksum-state ] unit-test

{ 300286872 } [ "Wikipedia" adler-32 checksum-bytes ] unit-test
{ 2679885283 } [ 10000 CHAR: a <string> adler-32 checksum-bytes ] unit-test
{ 2672940644 } [ 20000 0xff <repetition> >byte-array adler-32 checksum-bytes ] unit-test

! Streaming and idempotent get-checksum
{ 300286872 300286872 } [
    adler-32 [
        "Wikipedia" 2 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ 2679885283 } [
    10000 CHAR: a <string> >byte-array binary <byte-reader>
    adler-32 checksum-stream
] unit-test
