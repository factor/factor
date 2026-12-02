USING: byte-arrays checksums checksums.bsd io.encodings.binary
io.streams.byte-array kernel strings tools.test ;

{ 0 } [ "" bsd checksum-bytes ] unit-test
{ 15816 } [ "Wikipedia" bsd checksum-bytes ] unit-test
{ 47937 } [ 10000 CHAR: a <string> bsd checksum-bytes ] unit-test

! Streaming and idempotent get-checksum
{ 15816 15816 } [
    bsd [
        "Wiki" add-checksum-bytes
        "pedia" add-checksum-bytes
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ 47937 } [
    10000 CHAR: a <string> >byte-array binary <byte-reader>
    bsd checksum-stream
] unit-test
