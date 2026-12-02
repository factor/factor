USING: arrays byte-arrays checksums checksums.wyhash
io.encodings.binary io.streams.byte-array kernel sequences
tools.test ;

! Official wyhash final2 test vectors
{
    { 0x42bc986dc5eec4d3 "" 0 }
    { 0x84508dc903c31551 "a" 1 }
    { 0x0bc54887cfc9ecb1 "abc" 2 }
    { 0xadc146444841c430 "message digest" 3 }
    { 0x9a64e42e897195b9 "abcdefghijklmnopqrstuvwxyz" 4 }
    { 0x9199383239c32554 "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" 5 }
    { 0x7c1ccf6bba30f5a5 "12345678901234567890123456789012345678901234567890123456789012345678901234567890" 6 }
} [
    first3 [ 1array ] 2dip '[ _ _ <wyhash-final2> checksum-bytes ] unit-test
] each

! Official wyhash final3 test vectors
{
    { 0x42bc986dc5eec4d3 "" 0 }
    { 0x84508dc903c31551 "a" 1 }
    { 0x0bc54887cfc9ecb1 "abc" 2 }
    { 0x6e2ff3298208a67c "message digest" 3 }
    { 0x9a64e42e897195b9 "abcdefghijklmnopqrstuvwxyz" 4 }
    { 0x9199383239c32554 "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" 5 }
    { 0x7c1ccf6bba30f5a5 "12345678901234567890123456789012345678901234567890123456789012345678901234567890" 6 }
} [
    first3 [ 1array ] 2dip '[ _ _ <wyhash-final3> checksum-bytes ] unit-test
] each

! Official wyhash final4 test vectors (and default wyhash)
{
    { 0x0409638ee2bde459 "" 0 }
    { 0xa8412d091b5fe0a9 "a" 1 }
    { 0x32dd92e4b2915153 "abc" 2 }
    { 0x8619124089a3a16b "message digest" 3 }
    { 0x7a43afb61d7f5f40 "abcdefghijklmnopqrstuvwxyz" 4 }
    { 0xff42329b90e50d58 "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" 5 }
    { 0xc39cab13b115aad3 "12345678901234567890123456789012345678901234567890123456789012345678901234567890" 6 }
} [
    first3 [ 1array ] 2dip
    [ '[ _ _ <wyhash> checksum-bytes ] unit-test ]
    [ '[ _ _ <wyhash-final4> checksum-bytes ] unit-test ] 3bi
] each

! byte-array parity, 4..8 length branch, checksum mixin conformance
{ 0x8619124089a3a16b } [ "message digest" >byte-array 3 <wyhash> checksum-bytes ] unit-test
{ t } [ "123456" dup >byte-array [ 0 <wyhash-final2> checksum-bytes ] bi@ = ] unit-test
{ t } [ "123456" dup >byte-array [ 0 <wyhash-final3> checksum-bytes ] bi@ = ] unit-test
{ t } [ "123456" dup >byte-array [ 0 <wyhash> checksum-bytes ] bi@ = ] unit-test
{ t t t t } [
    0 <wyhash-final2> checksum?
    0 <wyhash-final3> checksum?
    0 <wyhash-final4> checksum?
    0 <wyhash> checksum?
] unit-test
{ 0x8619124089a3a16b } [
    "message digest" >byte-array binary <byte-reader> 3 <wyhash> checksum-stream
] unit-test
{ 0x8619124089a3a16b } [
    3 <wyhash> [
        "message " add-checksum-bytes
        "digest" add-checksum-bytes
        get-checksum
    ] with-checksum-state
] unit-test
