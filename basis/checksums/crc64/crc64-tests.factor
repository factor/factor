USING: byte-arrays checksums checksums.crc64 hex-strings
io.encodings.binary io.streams.byte-array kernel tools.test ;

! RevEng CRC-64 catalogue check vectors ("123456789" and "")
{ "0000000000000000" } [ "" crc64-ecma checksum-bytes bytes>hex-string ] unit-test
{ "6c40df5f0b497347" } [ "123456789" crc64-ecma checksum-bytes bytes>hex-string ] unit-test

{ "0000000000000000" } [ "" crc64-xz checksum-bytes bytes>hex-string ] unit-test
{ "995dc9bbdf1939fa" } [ "123456789" crc64-xz checksum-bytes bytes>hex-string ] unit-test

{ "0000000000000000" } [ "" crc64-nvme checksum-bytes bytes>hex-string ] unit-test
{ "ae8b14860a799888" } [ "123456789" crc64-nvme checksum-bytes bytes>hex-string ] unit-test

{ "0000000000000000" } [ "" crc64-iso checksum-bytes bytes>hex-string ] unit-test
{ "b90956c775a41001" } [ "123456789" crc64-iso checksum-bytes bytes>hex-string ] unit-test

! Streaming chunked updates and idempotent get-checksum (both reflected and non-reflected)
{ "6c40df5f0b497347" "6c40df5f0b497347" } [
    crc64-ecma [
        "1234" add-checksum-bytes
        "56789" add-checksum-bytes
        [ get-checksum bytes>hex-string ]
        [ get-checksum bytes>hex-string ] bi
    ] with-checksum-state
] unit-test

{ "ae8b14860a799888" "ae8b14860a799888" } [
    crc64-nvme [
        "1234" add-checksum-bytes
        "56789" add-checksum-bytes
        [ get-checksum bytes>hex-string ]
        [ get-checksum bytes>hex-string ] bi
    ] with-checksum-state
] unit-test

{ "995dc9bbdf1939fa" } [
    "123456789" >byte-array binary <byte-reader>
    crc64-xz checksum-stream bytes>hex-string
] unit-test
