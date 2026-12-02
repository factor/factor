USING: arrays byte-arrays checksums checksums.rapidhash
io.encodings.binary io.streams.byte-array kernel locals math
math.bitwise sequences tools.test ;
IN: checksums.rapidhash.tests

:: rapidhash-test-input ( n -- byte-array )
    0x123456789abcdef :> x!
    n [
        x x 13 shift 64 bits bitxor x!
        x x -7 shift bitxor x!
        x x 17 shift 64 bits bitxor x!
        x 0xff bitand
    ] B{ } replicate-as ;

! Official rapidhash v3 test vectors across all length branches (0..4096) and seeds
{
    { 0    0                  0x0338dc4be2cecdae }
    { 0    7                  0x4e02fb0b4ea60a26 }
    { 0    0x9e3779b97f4a7c15 0xe173cb3d9efa2720 }
    { 1    0                  0x17d43752fad7b371 }
    { 1    7                  0xb240f6891a20c091 }
    { 1    0x9e3779b97f4a7c15 0xd1c0679b11be29b3 }
    { 4    0                  0xa83387c822911ae7 }
    { 4    7                  0x19a127385fc79ace }
    { 4    0x9e3779b97f4a7c15 0x4bbff826b7734b03 }
    { 8    0                  0xfe55d07d5ecb6044 }
    { 8    7                  0x32826a4ba212935b }
    { 8    0x9e3779b97f4a7c15 0x2810f42acec48f65 }
    { 16   0                  0x8770dfdeb742eb5d }
    { 16   7                  0xf17bcb483ff57bde }
    { 16   0x9e3779b97f4a7c15 0xda702de22d0e6c40 }
    { 32   0                  0x3356dcb5b21044ea }
    { 32   7                  0x89ca268123072d90 }
    { 32   0x9e3779b97f4a7c15 0x9e587eda9bd87c60 }
    { 48   0                  0x5a9afd4e3b9d1b5f }
    { 48   7                  0x41a60f99ad356155 }
    { 48   0x9e3779b97f4a7c15 0x925561fa01c4b58b }
    { 64   0                  0x260ff83d12464890 }
    { 64   7                  0xdd7f19388000a87d }
    { 64   0x9e3779b97f4a7c15 0x4acb568d6ffb0e0f }
    { 80   0                  0xf1ff70490c52f254 }
    { 80   7                  0x9530b398ceb397cf }
    { 80   0x9e3779b97f4a7c15 0x7ce9780c52de3e6d }
    { 96   0                  0x8c2ff9fd3b6fe891 }
    { 96   7                  0xd0d26447638079bb }
    { 96   0x9e3779b97f4a7c15 0x327d603480ffd9a9 }
    { 112  0                  0x6cc552d3904131da }
    { 112  7                  0x492bde665d08807b }
    { 112  0x9e3779b97f4a7c15 0xdd44c599e7140d15 }
    { 113  0                  0x97aab3ec565c8c54 }
    { 113  7                  0x9d70a9384223be19 }
    { 113  0x9e3779b97f4a7c15 0x3fe71f330a5cdca5 }
    { 128  0                  0x928f8fc611f4a5d9 }
    { 128  7                  0xcd20161e14760a17 }
    { 128  0x9e3779b97f4a7c15 0xa2487fd646448e03 }
    { 224  0                  0x2366d8c10d610313 }
    { 224  7                  0x8b240ee659118b18 }
    { 224  0x9e3779b97f4a7c15 0x26c45d7bc7381db7 }
    { 225  0                  0x5552878929149158 }
    { 225  7                  0xcefdba34d071559b }
    { 225  0x9e3779b97f4a7c15 0x9a3ee0e567cf717c }
    { 337  0                  0x6c7b4267d5c997ff }
    { 337  7                  0x388c23fb16790024 }
    { 337  0x9e3779b97f4a7c15 0x79611e89c071b47c }
    { 4096 3                  0x594a8781b0f18fbd }
} [
    first3 1array -rot
    '[ _ rapidhash-test-input _ <rapidhash> checksum-bytes ] unit-test
] each

! String vs byte-array parity, stream, and checksum-state conformance
{ t } [
    "The quick brown fox jumps over the lazy dog"
    dup >byte-array [ 0 <rapidhash> checksum-bytes ] bi@ =
] unit-test

{ t } [ 0 <rapidhash> checksum? ] unit-test

{ 0x5552878929149158 } [
    225 rapidhash-test-input binary <byte-reader> 0 <rapidhash> checksum-stream
] unit-test

{ 0x5552878929149158 } [
    0 <rapidhash> [
        225 rapidhash-test-input 100 cut
        [ add-checksum-bytes ] bi@
        get-checksum
    ] with-checksum-state
] unit-test
