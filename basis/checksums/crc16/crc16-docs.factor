USING: byte-arrays help.markup help.syntax kernel math ;
IN: checksums.crc16

HELP: crc16
{ $class-description "The CRC-16/MODBUS checksum algorithm (polynomial 0x8005, reflected, initial value 0xffff, no final XOR), returning a 2-byte little-endian " { $link byte-array } "." } ;

HELP: crc16-params
{ $class-description "A parameterized CRC-16 checksum specification, returning a 2-byte big-endian " { $link byte-array } " by default." } ;

HELP: <crc16-params>
{ $values
    { "poly" integer }
    { "init" integer }
    { "xorout" integer }
    { "reflect-in?" boolean }
    { "reflect-out?" boolean }
    { "params" crc16-params }
}
{ $description "Constructs a parameterized CRC-16 checksum instance from its normal (non-reflected) 16-bit polynomial, initial register value, final XOR mask, and input/output bit-reflection flags." } ;

HELP: crc16-modbus
{ $var-description "CRC-16/MODBUS parameters (poly 0x8005, init 0xffff, reflected, xorout 0x0000), returning a 2-byte big-endian " { $link byte-array } "." } ;

HELP: crc16-arc
{ $var-description "CRC-16/ARC (IBM/ANSI/LHA) parameters (poly 0x8005, init 0x0000, reflected, xorout 0x0000)." } ;

HELP: crc16-ccitt-false
{ $var-description "CRC-16/IBM-3740 (CCITT-FALSE) parameters (poly 0x1021, init 0xffff, non-reflected, xorout 0x0000)." } ;

HELP: crc16-xmodem
{ $var-description "CRC-16/XMODEM parameters (poly 0x1021, init 0x0000, non-reflected, xorout 0x0000)." } ;

HELP: crc16-kermit
{ $var-description "CRC-16/KERMIT (CCITT-TRUE) parameters (poly 0x1021, init 0x0000, reflected, xorout 0x0000)." } ;

HELP: crc16-x25
{ $var-description "CRC-16/IBM-SDLC (X-25 / ISO-HDLC) parameters (poly 0x1021, init 0xffff, reflected, xorout 0xffff)." } ;

HELP: crc16-usb
{ $var-description "CRC-16/USB parameters (poly 0x8005, init 0xffff, reflected, xorout 0xffff)." } ;

ARTICLE: "checksums.crc16" "CRC-16 checksums"
"The " { $vocab-link "checksums.crc16" } " vocabulary implements CRC-16/MODBUS (" { $link crc16 } ") as well as standard parameterized CRC-16 variants."
{ $subsections
    crc16
    crc16-params
    <crc16-params>
    crc16-modbus
    crc16-arc
    crc16-ccitt-false
    crc16-xmodem
    crc16-kermit
    crc16-x25
    crc16-usb
} ;

ABOUT: "checksums.crc16"
