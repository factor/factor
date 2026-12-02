USING: byte-arrays checksums checksums.blake2 grouping
hex-strings io.encodings.binary io.streams.byte-array kernel
sequences strings tools.test ;

! BLAKE2b reference vectors (RFC 7693 / hashlib.blake2b)
{ "786a02f742015903c6c6fd852552d272912f4740e15847618a86e217f71f5419d25e1031afee585313896444934eb04b903a685b1448b755d56f701afe9be2ce" } [
    "" blake2b checksum-bytes bytes>hex-string
] unit-test
{ "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923" } [
    "abc" blake2b checksum-bytes bytes>hex-string
] unit-test
{ "a8add4bdddfd93e4877d2746e62817b116364a1fa7bc148d95090bc7333b3673f82401cf7aa2e4cb1ecd90296e3f14cb5413f8ed77be73045b13914cdcd6a918" } [
    "The quick brown fox jumps over the lazy dog" blake2b checksum-bytes bytes>hex-string
] unit-test
{ "2319e3789c47e2daa5fe807f61bec2a1a6537fa03f19ff32e87eecbfd64b7e0e8ccff439ac333b040f19b0c4ddd11a61e24ac1fe0f10a039806c5dcc0da3d115" } [
    128 <iota> >byte-array blake2b checksum-bytes bytes>hex-string
] unit-test
{ "1ecc896f34d3f9cac484c73f75f6a5fb58ee6784be41b35f46067b9c65c63a6794d3d744112c653f73dd7deb6666204c5a9bfa5b46081fc10fdbe7884fa5cbf8" } [
    256 <iota> >byte-array blake2b checksum-bytes bytes>hex-string
] unit-test
{ "bddd813c634239723171ef3fee98579b94964e3bb1cb3e427262c8c068d52319" } [
    "abc" 32 <blake2b> checksum-bytes bytes>hex-string
] unit-test
{ "cae66941d9efbd404e4d88758ea67670" } [
    "" 16 <blake2b> checksum-bytes bytes>hex-string
] unit-test
{ "10ebb67700b1868efb4417987acf4690ae9d972fb7a590c2f02871799aaa4786b5e996e8f0f4eb981fc214b005f42d2ff4233499391653df7aefcbc13fc51568" } [
    "" 64 64 <iota> >byte-array <blake2b-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "ad8972129f4fe4b941a2bcd439396e4bc0120b80a408dd81b9f5e746ad37b911aea2f9ac576310105a635c78a54db8b6ed26591dfaaf50df1a1f5b2205992a01" } [
    "abc" 64 "secret-key" <blake2b-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "2ca58a6d27f4d63755405d4ad4fef83c42dad99b5213b0b26d327870cb8fe935" } [
    200 CHAR: a <string> 32 "0123456789abcdef" <blake2b-keyed> checksum-bytes bytes>hex-string
] unit-test

! BLAKE2s reference vectors (RFC 7693 / hashlib.blake2s)
{ "69217a3079908094e11121d042354a7c1f55b6482ca1a51e1b250dfd1ed0eef9" } [
    "" blake2s checksum-bytes bytes>hex-string
] unit-test
{ "508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982" } [
    "abc" blake2s checksum-bytes bytes>hex-string
] unit-test
{ "606beeec743ccbeff6cbcdf5d5302aa855c256c29b88c8ed331ea1a6bf3c8812" } [
    "The quick brown fox jumps over the lazy dog" blake2s checksum-bytes bytes>hex-string
] unit-test
{ "56f34e8b96557e90c1f24b52d0c89d51086acf1b00f634cf1dde9233b8eaaa3e" } [
    64 <iota> >byte-array blake2s checksum-bytes bytes>hex-string
] unit-test
{ "2b033f9f5ba9cf20671da79e492f41545e673b562603945ffed09662fd92321a" } [
    200 CHAR: a <string> blake2s checksum-bytes bytes>hex-string
] unit-test
{ "aa4938119b1dc7b87cbad0ffd200d0ae" } [
    "abc" 16 <blake2s> checksum-bytes bytes>hex-string
] unit-test
{ "48a8997da407876b3d79c0d92325ad3b89cbb754d86ab71aee047ad345fd2c49" } [
    "" 32 32 <iota> >byte-array <blake2s-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "f0069d538754b2b4dbed0816d642eb89ee5858f1517923651c40c9677567077e" } [
    "abc" 32 "secret-key" <blake2s-keyed> checksum-bytes bytes>hex-string
] unit-test
{ "11c3e39b020b709d4557dcc81e9ed6f293d5eee7" } [
    100 CHAR: b <string> 20 "0123456789abcdef" <blake2s-keyed> checksum-bytes bytes>hex-string
] unit-test

! Streaming chunked updates, exact block boundaries, and idempotent get-checksum
{
    "1ecc896f34d3f9cac484c73f75f6a5fb58ee6784be41b35f46067b9c65c63a6794d3d744112c653f73dd7deb6666204c5a9bfa5b46081fc10fdbe7884fa5cbf8"
    "1ecc896f34d3f9cac484c73f75f6a5fb58ee6784be41b35f46067b9c65c63a6794d3d744112c653f73dd7deb6666204c5a9bfa5b46081fc10fdbe7884fa5cbf8"
} [
    blake2b [
        256 <iota> >byte-array 19 <groups>
        [ add-checksum-bytes ] each
        [ get-checksum bytes>hex-string ]
        [ get-checksum bytes>hex-string ] bi
    ] with-checksum-state
] unit-test

{
    "2b033f9f5ba9cf20671da79e492f41545e673b562603945ffed09662fd92321a"
    "2b033f9f5ba9cf20671da79e492f41545e673b562603945ffed09662fd92321a"
} [
    blake2s [
        200 CHAR: a <string> >byte-array 13 <groups>
        [ add-checksum-bytes ] each
        [ get-checksum bytes>hex-string ]
        [ get-checksum bytes>hex-string ] bi
    ] with-checksum-state
] unit-test

{ "2319e3789c47e2daa5fe807f61bec2a1a6537fa03f19ff32e87eecbfd64b7e0e8ccff439ac333b040f19b0c4ddd11a61e24ac1fe0f10a039806c5dcc0da3d115" } [
    128 <iota> >byte-array binary <byte-reader> blake2b checksum-stream bytes>hex-string
] unit-test
