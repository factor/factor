USING: byte-arrays checksums checksums.blake3 grouping
hex-strings io.encodings.binary io.streams.byte-array kernel
math sequences tools.test ;
IN: checksums.blake3.tests

: blake3-test-input ( n -- byte-array )
    <iota> [ 251 mod ] B{ } map-as ;

CONSTANT: blake3-test-key "whats the Elvish word for friend"
CONSTANT: blake3-test-ctx "BLAKE3 2019-12-27 16:29:52 test vectors context"

! Official BLAKE3 test vectors: hash mode (0, 1, 64, 1024, 1025, 2048, 3072)
{ "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262" } [
    0 blake3-test-input blake3 checksum-bytes bytes>hex-string
] unit-test
{ "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213" } [
    1 blake3-test-input blake3 checksum-bytes bytes>hex-string
] unit-test
{ "4eed7141ea4a5cd4b788606bd23f46e212af9cacebacdc7d1f4c6dc7f2511b98" } [
    64 blake3-test-input blake3 checksum-bytes bytes>hex-string
] unit-test
{ "42214739f095a406f3fc83deb889744ac00df831c10daa55189b5d121c855af7" } [
    1024 blake3-test-input blake3 checksum-bytes bytes>hex-string
] unit-test
{ "d00278ae47eb27b34faecf67b4fe263f82d5412916c1ffd97c8cb7fb814b8444" } [
    1025 blake3-test-input blake3 checksum-bytes bytes>hex-string
] unit-test
{ "e776b6028c7cd22a4d0ba182a8bf62205d2ef576467e838ed6f2529b85fba24a" } [
    2048 blake3-test-input blake3 checksum-bytes bytes>hex-string
] unit-test
{ "b98cb0ff3623be03326b373de6b9095218513e64f1ee2edd2525c7ad1e5cffd2" } [
    3072 blake3-test-input blake3 checksum-bytes bytes>hex-string
] unit-test

! Official BLAKE3 test vectors: keyed hash mode
{ "6d7878dfff2f485635d39013278ae14f1454b8c0a3a2d34bc1ab38228a80c95b" } [
    1 blake3-test-input blake3-test-key <blake3-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "ba8ced36f327700d213f120b1a207a3b8c04330528586f414d09f2f7d9ccb7e6" } [
    64 blake3-test-input blake3-test-key <blake3-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "75c46f6f3d9eb4f55ecaaee480db732e6c2105546f1e675003687c31719c7ba4" } [
    1024 blake3-test-input blake3-test-key <blake3-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "357dc55de0c7e382c900fd6e320acc04146be01db6a8ce7210b7189bd664ea69" } [
    1025 blake3-test-input blake3-test-key <blake3-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "879cf1fa2ea0e79126cb1063617a05b6ad9d0b696d0d757cf053439f60a99dd1" } [
    2048 blake3-test-input blake3-test-key <blake3-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "044a0e7b172a312dc02a4c9a818c036ffa2776368d7f528268d2e6b5df191770" } [
    3072 blake3-test-input blake3-test-key <blake3-keyed> checksum-bytes bytes>hex-string
] unit-test

! Official BLAKE3 test vectors: derive-key mode
{ "b3e2e340a117a499c6cf2398a19ee0d29cca2bb7404c73063382693bf66cb06c" } [
    1 blake3-test-input blake3-test-ctx <blake3-derive-key> checksum-bytes bytes>hex-string
] unit-test
{ "a5c4a7053fa86b64746d4bb688d06ad1f02a18fce9afd3e818fefaa7126bf73e" } [
    64 blake3-test-input blake3-test-ctx <blake3-derive-key> checksum-bytes bytes>hex-string
] unit-test
{ "7356cd7720d5b66b6d0697eb3177d9f8d73a4a5c5e968896eb6a689684302706" } [
    1024 blake3-test-input blake3-test-ctx <blake3-derive-key> checksum-bytes bytes>hex-string
] unit-test
{ "effaa245f065fbf82ac186839a249707c3bddf6d3fdda22d1b95a3c970379bcb" } [
    1025 blake3-test-input blake3-test-ctx <blake3-derive-key> checksum-bytes bytes>hex-string
] unit-test
{ "7b2945cb4fef70885cc5d78a87bf6f6207dd901ff239201351ffac04e1088a23" } [
    2048 blake3-test-input blake3-test-ctx <blake3-derive-key> checksum-bytes bytes>hex-string
] unit-test
{ "050df97f8c2ead654d9bb3ab8c9178edcd902a32f8495949feadcc1e0480c46b" } [
    3072 blake3-test-input blake3-test-ctx <blake3-derive-key> checksum-bytes bytes>hex-string
] unit-test

! XOF (131-byte multi-block root output)
{ "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262e00f03e7b69af26b7faaf09fcd333050338ddfe085b8cc869ca98b206c08243a26f5487789e8f660afe6c99ef9e0c52b92e7393024a80459cf91f476f9ffdbda7001c22e159b402631f277ca96f2defdf1078282314e763699a31c5363165421cce14d" } [
    "" 131 <blake3> checksum-bytes bytes>hex-string
] unit-test

! Multi-chunk streaming, idempotent get-checksum, and checksum-stream
{
    "b98cb0ff3623be03326b373de6b9095218513e64f1ee2edd2525c7ad1e5cffd2"
    "b98cb0ff3623be03326b373de6b9095218513e64f1ee2edd2525c7ad1e5cffd2"
} [
    blake3 [
        3072 blake3-test-input 137 <groups>
        [ add-checksum-bytes ] each
        [ get-checksum bytes>hex-string ]
        [ get-checksum bytes>hex-string ] bi
    ] with-checksum-state
] unit-test

{ "b98cb0ff3623be03326b373de6b9095218513e64f1ee2edd2525c7ad1e5cffd2" } [
    3072 blake3-test-input binary <byte-reader> blake3 checksum-stream bytes>hex-string
] unit-test
