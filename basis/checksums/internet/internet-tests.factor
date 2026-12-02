! Copyright (C) 2010 John Benediktsson
! See https://factorcode.org/license.txt for BSD license
USING: byte-arrays checksums checksums.internet grouping
io.encodings.binary io.streams.byte-array kernel sequences
tools.test ;

{ B{ 255 255 } } [ { } internet checksum-bytes ] unit-test
{ B{ 254 255 } } [ { 1 } internet checksum-bytes ] unit-test
{ B{ 254 253 } } [ { 1 2 } internet checksum-bytes ] unit-test
{ B{ 251 253 } } [ { 1 2 3 } internet checksum-bytes ] unit-test

! RFC 1071 section 3 example (~0xddf2 = 0x220d)
{ B{ 34 13 } } [
    B{
        0x00 0x01
        0xf2 0x03
        0xf4 0xf5
        0xf6 0xf7
    } internet checksum-bytes
] unit-test

! Odd-length input
{ B{ 33 13 } } [
    B{ 0x00 0x01 0xf2 0x03 0xf4 0xf5 0xf6 0xf7 0x01 } internet checksum-bytes
] unit-test

! Large input (>= 131,077 bytes) requiring > 2 carry folds
{ B{ 254 255 } } [
    131076 255 <repetition> >byte-array B{ 1 } append
    internet checksum-bytes
] unit-test

! Odd-chunk streaming parity and idempotent get-checksum
{ B{ 33 13 } B{ 33 13 } } [
    internet [
        B{ 0x00 0x01 0xf2 0x03 0xf4 0xf5 0xf6 0xf7 0x01 }
        1 <groups> [ add-checksum-bytes ] each
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ B{ 34 13 } } [
    B{ 0x00 0x01 0xf2 0x03 0xf4 0xf5 0xf6 0xf7 }
    binary <byte-reader> internet checksum-stream
] unit-test
