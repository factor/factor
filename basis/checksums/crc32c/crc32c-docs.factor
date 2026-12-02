USING: byte-arrays checksums help.markup help.syntax ;
IN: checksums.crc32c

HELP: crc32c
{ $class-description "The CRC-32C (Castagnoli, polynomial 0x1edc6f41 / reflected 0x82f63b78) checksum algorithm, returning a 4-byte big-endian " { $link byte-array } "." } ;

ARTICLE: "checksums.crc32c" "CRC-32C checksum"
"The " { $vocab-link "checksums.crc32c" } " vocabulary implements the CRC-32C (Castagnoli) checksum algorithm (RFC 3720 / iSCSI, NVMe, ext4, Btrfs, ZFS, RocksDB, gRPC) using the " { $link checksum } " protocol."
{ $subsections crc32c } ;

ABOUT: "checksums.crc32c"
