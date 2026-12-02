USING: byte-arrays checksums help.markup help.syntax kernel math ;
IN: checksums.crc64

HELP: crc64-params
{ $class-description "A parameterized CRC-64 checksum specification, returning an 8-byte big-endian " { $link byte-array } "." } ;

HELP: <crc64-params>
{ $values
    { "poly" integer }
    { "init" integer }
    { "xorout" integer }
    { "reflect-in?" boolean }
    { "reflect-out?" boolean }
    { "params" crc64-params }
}
{ $description "Constructs a parameterized CRC-64 checksum instance from its normal (non-reflected) 64-bit polynomial, initial register value, final XOR mask, and input/output bit-reflection flags." } ;

HELP: crc64-ecma
{ $var-description "CRC-64/ECMA-182 parameters (poly 0x42f0e1eba9ea3693, init 0, non-reflected, xorout 0)." } ;

HELP: crc64-xz
{ $var-description "CRC-64/XZ (GO-ECMA) parameters (poly 0x42f0e1eba9ea3693, init 0xffffffffffffffff, reflected, xorout 0xffffffffffffffff)." } ;

HELP: crc64-nvme
{ $var-description "CRC-64/NVME parameters (poly 0xad93d23594c93659, init 0xffffffffffffffff, reflected, xorout 0xffffffffffffffff)." } ;

HELP: crc64-iso
{ $var-description "CRC-64/GO-ISO (ISO-3309) parameters (poly 0x000000000000001b, init 0xffffffffffffffff, reflected, xorout 0xffffffffffffffff)." } ;

ARTICLE: "checksums.crc64" "CRC-64 checksums"
"The " { $vocab-link "checksums.crc64" } " vocabulary implements parameterized 64-bit cyclic redundancy checks including " { $link crc64-ecma } ", " { $link crc64-xz } ", " { $link crc64-nvme } ", and " { $link crc64-iso } " using the " { $link checksum } " protocol."
{ $subsections
    crc64-params
    <crc64-params>
    crc64-ecma
    crc64-xz
    crc64-nvme
    crc64-iso
} ;

ABOUT: "checksums.crc64"
