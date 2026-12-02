! Copyright (C) 2016 Alexander Ilin.
! See https://factorcode.org/license.txt for BSD license.
USING: checksums checksums.crc16 io.encodings.binary
io.streams.byte-array kernel tools.test ;

! Legacy crc16 (CRC-16/MODBUS, little-endian output)
{ B{ 0xff 0xff } } [ "" crc16 checksum-bytes ] unit-test
{ B{ 0x37 0x4b } } [ "123456789" crc16 checksum-bytes ] unit-test
{ B{ 0xb8 0x80 } } [
    B{ 0x01 0x04 0x02 0xFF 0xFF } crc16 checksum-bytes
] unit-test

{ B{ 0x21 0xc1 } } [
    B{ 0x68 0x11 0x08 0x18 0x00 0x00 0x01 0x43 0x04 0x6e 0xda }
    crc16 checksum-bytes
] unit-test

! checksum-lines must match joining with "\n" (no trailing newline)
{ t } [
    { "foo" "bar" } crc16 checksum-lines
    "foo\nbar" crc16 checksum-bytes =
] unit-test

! Standard CRC-16 RevEng catalogue check vectors ("123456789" and "")
{ B{ 0x4b 0x37 } } [ "123456789" crc16-modbus checksum-bytes ] unit-test
{ B{ 0xff 0xff } } [ "" crc16-modbus checksum-bytes ] unit-test

{ B{ 0xbb 0x3d } } [ "123456789" crc16-arc checksum-bytes ] unit-test
{ B{ 0x00 0x00 } } [ "" crc16-arc checksum-bytes ] unit-test

{ B{ 0x29 0xb1 } } [ "123456789" crc16-ccitt-false checksum-bytes ] unit-test
{ B{ 0xff 0xff } } [ "" crc16-ccitt-false checksum-bytes ] unit-test

{ B{ 0x31 0xc3 } } [ "123456789" crc16-xmodem checksum-bytes ] unit-test
{ B{ 0x00 0x00 } } [ "" crc16-xmodem checksum-bytes ] unit-test

{ B{ 0x21 0x89 } } [ "123456789" crc16-kermit checksum-bytes ] unit-test
{ B{ 0x00 0x00 } } [ "" crc16-kermit checksum-bytes ] unit-test

{ B{ 0x90 0x6e } } [ "123456789" crc16-x25 checksum-bytes ] unit-test
{ B{ 0x00 0x00 } } [ "" crc16-x25 checksum-bytes ] unit-test

{ B{ 0xb4 0xc8 } } [ "123456789" crc16-usb checksum-bytes ] unit-test
{ B{ 0x00 0x00 } } [ "" crc16-usb checksum-bytes ] unit-test

! Streaming and idempotent get-checksum (both reflected and non-reflected)
{ B{ 0x37 0x4b } B{ 0x37 0x4b } } [
    crc16 [
        "1234" add-checksum-bytes
        "56789" add-checksum-bytes
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ B{ 0x29 0xb1 } B{ 0x29 0xb1 } } [
    crc16-ccitt-false [
        "1234" add-checksum-bytes
        "56789" add-checksum-bytes
        [ get-checksum ] [ get-checksum ] bi
    ] with-checksum-state
] unit-test

{ B{ 0x31 0xc3 } } [
    B{ 0x31 0x32 0x33 0x34 0x35 0x36 0x37 0x38 0x39 }
    binary <byte-reader> crc16-xmodem checksum-stream
] unit-test
