USING: byte-arrays checksums checksums.hmac checksums.sha3
grouping hex-strings io.encodings.binary io.streams.byte-array
kernel sequences strings tools.test ;

! NIST FIPS 202 SHA3-224
{ "6b4e03423667dbb73b6e15454f0eb1abd4597f9a1b078e3f5b5a6bc7" } [
    "" sha3-224 checksum-bytes bytes>hex-string
] unit-test
{ "e642824c3f8cf24ad09234ee7d3c766fc9a3a5168d0c94ad73b46fdf" } [
    "abc" sha3-224 checksum-bytes bytes>hex-string
] unit-test
{ "d15dadceaa4d5d7bb3b48f446421d542e08ad8887305e28d58335795" } [
    "The quick brown fox jumps over the lazy dog" sha3-224 checksum-bytes bytes>hex-string
] unit-test
{ "455e0ccfc6010738ed93a793dffd79aff36debbd1a7eb6621bd6c722" } [
    200 CHAR: a <string> sha3-224 checksum-bytes bytes>hex-string
] unit-test
{ "2461344b84416db8fe01c2a4966fea019590c231dd5724c1bfc26745" } [
    1000 CHAR: a <string> sha3-224 checksum-bytes bytes>hex-string
] unit-test

! NIST FIPS 202 SHA3-256
{ "a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a" } [
    "" sha3-256 checksum-bytes bytes>hex-string
] unit-test
{ "3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532" } [
    "abc" sha3-256 checksum-bytes bytes>hex-string
] unit-test
{ "69070dda01975c8c120c3aada1b282394e7f032fa9cf32f4cb2259a0897dfc04" } [
    "The quick brown fox jumps over the lazy dog" sha3-256 checksum-bytes bytes>hex-string
] unit-test
{ "cce34485baf2bf2aca99b94833892a4f52896d3d153f7b840cc4f9fe695f1387" } [
    200 CHAR: a <string> sha3-256 checksum-bytes bytes>hex-string
] unit-test
{ "8f3934e6f7a15698fe0f396b95d8c4440929a8fa6eae140171c068b4549fbf81" } [
    1000 CHAR: a <string> sha3-256 checksum-bytes bytes>hex-string
] unit-test

! NIST FIPS 202 SHA3-384
{ "0c63a75b845e4f7d01107d852e4c2485c51a50aaaa94fc61995e71bbee983a2ac3713831264adb47fb6bd1e058d5f004" } [
    "" sha3-384 checksum-bytes bytes>hex-string
] unit-test
{ "ec01498288516fc926459f58e2c6ad8df9b473cb0fc08c2596da7cf0e49be4b298d88cea927ac7f539f1edf228376d25" } [
    "abc" sha3-384 checksum-bytes bytes>hex-string
] unit-test
{ "7063465e08a93bce31cd89d2e3ca8f602498696e253592ed26f07bf7e703cf328581e1471a7ba7ab119b1a9ebdf8be41" } [
    "The quick brown fox jumps over the lazy dog" sha3-384 checksum-bytes bytes>hex-string
] unit-test
{ "f97756776c1874724c94a8008f7f155553b4bf00fbf8fbeac246624ad59c258a3c0977d9f2543d7cbd75b9ac8fdc0d40" } [
    200 CHAR: a <string> sha3-384 checksum-bytes bytes>hex-string
] unit-test

! NIST FIPS 202 SHA3-512
{ "a69f73cca23a9ac5c8b567dc185a756e97c982164fe25859e0d1dcc1475c80a615b2123af1f5f94c11e3e9402c3ac558f500199d95b6d3e301758586281dcd26" } [
    "" sha3-512 checksum-bytes bytes>hex-string
] unit-test
{ "b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0" } [
    "abc" sha3-512 checksum-bytes bytes>hex-string
] unit-test
{ "01dedd5de4ef14642445ba5f5b97c15e47b9ad931326e4b0727cd94cefc44fff23f07bf543139939b49128caf436dc1bdee54fcb24023a08d9403f9b4bf0d450" } [
    "The quick brown fox jumps over the lazy dog" sha3-512 checksum-bytes bytes>hex-string
] unit-test
{ "eae6c85c6904f11075de9f9d5e1064371d000510fa3d2d79d40cf9be34892fb01859d0a0234e138bcb0ad5c84f6c0dca226a414b0c9a2897cb695f5185fe36ec" } [
    200 CHAR: a <string> sha3-512 checksum-bytes bytes>hex-string
] unit-test

! SHAKE128 (single-block and multi-block squeeze)
{ "7f9c2ba4e88f827d616045507605853e" } [
    "" 16 <shake-128> checksum-bytes bytes>hex-string
] unit-test
{ "5881092dd818bf5cf8a3ddb793fbcba74097d5c526a6d35f97b83351940f2cc8" } [
    "abc" 32 <shake-128> checksum-bytes bytes>hex-string
] unit-test
{ "70ac9b97e891be583e08929ce4cce50d346b05f9597356d6af94d4643d2af3b67eb416f94f88a5339f507173ea86c5abff2e1d1087032ddc93e06467ef256c277bf49fc94dc03497c52864bb83f1bf4ee8569bfc78474e5f82e8c99a74d5ca2b1ec32bb54838959cd701350b3977e1e6f722884a6c701118df3e3174ad2289440852d03657dfa0b96ac86fb29d88212c19390c0502a62f71f92fc6ddf18c5baa3d66303991213d7964b4d4c81dbb9046a777cf93d39263645a2f90743735045b9df9c4c0ced169f8" } [
    200 CHAR: a <string> 200 <shake-128> checksum-bytes bytes>hex-string
] unit-test

! SHAKE256 (single-block and multi-block squeeze)
{ "46b9dd2b0ba88d13233b3feb743eeb243fcd52ea62b81b82b50c27646ed5762fd75dc4ddd8c0f200cb05019d67b592f6fc821c49479ab48640292eacb3b7c4be" } [
    "" 64 <shake-256> checksum-bytes bytes>hex-string
] unit-test
{ "e49647491c9d12d125a2f75826c96f6307d2fabebcbb9fb1616d76b09499380e8bcf60f72750879140e73fb7453a979b69d25efa8de613462f108ce7f2f1d7c5e444637301336604f42850beddef9434234ccc7d84196841069a7105379ca1e5c6f79db0e8a7ef1f1ac2f55a76c5c355ddcd4cbac02037a93e18b0091df839a02a53df3e5af7a2811b70369652d13019887159d3fc9e8d36f0691168b3c7ec1d88a1297c11c020ffa64166889651fcb8cc9e3170973701d8cf46faee26a9f8bae301ba265a442bff" } [
    200 CHAR: a <string> 200 <shake-256> checksum-bytes bytes>hex-string
] unit-test

! Streaming chunked updates, byte-array parity, and idempotent get-checksum
{
    "8f3934e6f7a15698fe0f396b95d8c4440929a8fa6eae140171c068b4549fbf81"
    "8f3934e6f7a15698fe0f396b95d8c4440929a8fa6eae140171c068b4549fbf81"
} [
    sha3-256 [
        1000 CHAR: a <string> >byte-array 17 <groups>
        [ add-checksum-bytes ] each
        [ get-checksum bytes>hex-string ]
        [ get-checksum bytes>hex-string ] bi
    ] with-checksum-state
] unit-test

! Exact block-size-minus-1 boundary (pos == rate - 1: domain and 0x80 overlap)
{ t } [
    135 CHAR: x <string> sha3-256 checksum-bytes
    sha3-256 [
        100 CHAR: x <string> add-checksum-bytes
        35 CHAR: x <string> add-checksum-bytes
        get-checksum
    ] with-checksum-state =
] unit-test

! Stream and HMAC-SHA3 compatibility
{ "8f3934e6f7a15698fe0f396b95d8c4440929a8fa6eae140171c068b4549fbf81" } [
    1000 CHAR: a <string> >byte-array binary <byte-reader>
    sha3-256 checksum-stream bytes>hex-string
] unit-test

{ t } [
    "key" "The quick brown fox jumps over the lazy dog" sha3-256 hmac-bytes
    length 32 =
] unit-test
