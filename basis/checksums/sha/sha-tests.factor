USING: arrays checksums checksums.sha checksums.sha.private
hex-strings io.encodings.binary io.streams.byte-array kernel
random sequences tools.test ;
IN: checksums.sha.tests

{ "a9993e364706816aba3e25717850c26c9cd0d89d" } [ "abc" sha1 checksum-bytes bytes>hex-string ] unit-test
{ "84983e441c3bd26ebaae4aa1f95129e5e54670f1" } [ "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq" sha1 checksum-bytes bytes>hex-string ] unit-test
! [ "34aa973cd4c4daa4f61eeb2bdbad27316534016f" ] [ 1000000 CHAR: a fill string>sha1str ] unit-test ! takes a long time...
{ "dea356a2cddd90c7a7ecedc5ebb563934f460452" } [ "0123456701234567012345670123456701234567012345670123456701234567"
10 swap <array> concat sha1 checksum-bytes bytes>hex-string ] unit-test


{ "75388b16512776cc5dba5da1fd890150b0c6455cb4f58b1952522525" }
[
    "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
    sha-224 checksum-bytes bytes>hex-string
] unit-test

{ "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" }
[ "" sha-256 checksum-bytes bytes>hex-string ] unit-test

{ "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" }
[ "abc" sha-256 checksum-bytes bytes>hex-string ] unit-test

{ "f7846f55cf23e14eebeab5b4e1550cad5b509e3348fbc4efa3a1413d393cb650" }
[ "message digest" sha-256 checksum-bytes bytes>hex-string ] unit-test

{ "71c480df93d6ae2f1efad1447c66c9525e316218cf51fc8d9ed832f2daf18b73" }
[ "abcdefghijklmnopqrstuvwxyz" sha-256 checksum-bytes bytes>hex-string ] unit-test

{ "db4bfcbd4da0cd85a60c3c37d3fbd8805c77f15fc6b1fdfe614ee0a7c8fdb4c0" }
[
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
    sha-256 checksum-bytes bytes>hex-string
] unit-test

{ "f371bc4a311f2b009eef952dd83ca80e2b60026c8e935592d0f9c308453c813e" }
[
    "12345678901234567890123456789012345678901234567890123456789012345678901234567890"
    sha-256 checksum-bytes bytes>hex-string
] unit-test


! SHA-224 empty & short vectors
{ "d14a028c2a3a2bc9476102bb288234c415a2b01f828ea62ac5b3e42f" }
[ "" sha-224 checksum-bytes bytes>hex-string ] unit-test
{ "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7" }
[ "abc" sha-224 checksum-bytes bytes>hex-string ] unit-test

! SHA-384 vectors (FIPS 180-4)
{ "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b" }
[ "" sha-384 checksum-bytes bytes>hex-string ] unit-test
{ "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7" }
[ "abc" sha-384 checksum-bytes bytes>hex-string ] unit-test
{ "09330c33f71147e83d192fc782cd1b4753111b173b3b05d22fa08086e3b0f712fcc7c71a557e2db966c3e9fa91746039" }
[ "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu" sha-384 checksum-bytes bytes>hex-string ] unit-test

! SHA-512 vectors (FIPS 180-4)
{ "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e" }
[ "" sha-512 checksum-bytes bytes>hex-string ] unit-test
{ "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f" }
[ "abc" sha-512 checksum-bytes bytes>hex-string ] unit-test
{ "8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909" }
[ "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu" sha-512 checksum-bytes bytes>hex-string ] unit-test

! SHA-512/224 and SHA-512/256 vectors (FIPS 180-4)
{ "6ed0dd02806fa89e25de060c19d3ac86cabb87d6a0ddd05c333b84f4" }
[ "" sha-512/224 checksum-bytes bytes>hex-string ] unit-test
{ "4634270f707b6a54daae7530460842e20e37ed265ceee9a43e8924aa" }
[ "abc" sha-512/224 checksum-bytes bytes>hex-string ] unit-test
{ "c672b8d1ef56ed28ab87c3622c5114069bdd3ad7b8f9737498d0c01ecef0967a" }
[ "" sha-512/256 checksum-bytes bytes>hex-string ] unit-test
{ "53048e2681941ef99b2e29b76b4c7dabe4c2d0c634fc6d46e0e2f13107e7af23" }
[ "abc" sha-512/256 checksum-bytes bytes>hex-string ] unit-test

! SHA-384 / SHA-512 / SHA-512/224 / SHA-512/256 streaming & idempotency
{ t } [
    sha-384 [
        "abc" add-checksum-bytes [ get-checksum ] [ get-checksum ] bi =
    ] with-checksum-state
] unit-test
{ t } [
    sha-512 [
        "abc" add-checksum-bytes [ get-checksum ] [ get-checksum ] bi =
    ] with-checksum-state
] unit-test

{
    t
} [
    <sha1-state> "asdf" binary <byte-reader> add-checksum-stream
    [ get-checksum ] [ get-checksum ] bi =
] unit-test

{
    t
} [
    <sha-256-state> "asdf" binary <byte-reader> add-checksum-stream
    [ get-checksum ] [ get-checksum ] bi =
] unit-test

{
    t
} [
    <sha-224-state> "asdf" binary <byte-reader> add-checksum-stream
    [ get-checksum ] [ get-checksum ] bi =
] unit-test


CONSTANT: bytes-a B{ 0 1 0 0 0 0 0 0 }
CONSTANT: bytes-b B{ 1 2 3 4 5 6 7 8 }
{ t } [
    sha1 initialize-checksum-state bytes-a bytes-b append add-checksum-bytes get-checksum
    sha1 initialize-checksum-state bytes-a add-checksum-bytes bytes-b add-checksum-bytes get-checksum =
] unit-test

: incremental-checksum ( algorithm seqs -- checksum )
    [ initialize-checksum-state ] dip
    [ add-checksum-bytes ] each get-checksum ;

: one-go-checksum ( algorithm seqs -- checksum )
    [ initialize-checksum-state ] dip
    concat add-checksum-bytes get-checksum ;

ERROR: checksums-differ algorithm seq incremental-checksum one-go-checksum ;
: compare-checksum-calculations ( algorithm seq -- ? )
    2dup [ incremental-checksum ] [ one-go-checksum ] 2bi 2dup = [
        4drop t
    ] [
        checksums-differ
    ] if ;

{ t } [ 100 <iota> [ drop sha1 100 [ 100 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test
{ t } [ 100 <iota> [ drop sha1 20 [ 20 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test
{ t } [ 100 <iota> [ drop sha1 10 [ 10 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test
{ t } [ 20 <iota> [ drop sha-256 20 [ 20 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test
{ t } [ 20 <iota> [ drop sha-384 20 [ 30 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test
{ t } [ 20 <iota> [ drop sha-512 20 [ 30 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test
{ t } [ 20 <iota> [ drop sha-512/224 20 [ 30 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test
{ t } [ 20 <iota> [ drop sha-512/256 20 [ 30 random random-bytes ] replicate compare-checksum-calculations ] all? ] unit-test

{ t } [ sha1 {
    B{ 105 27 166 214 73 114 110 }
    B{ 39 162 16 218 0 42 }
    B{ 129 235 197 233 }
    B{ 61 29 254 66 67 }
    B{ 28 236 253 45 240 123 134 191 22 }
    B{ 220 27 205 59 27 48 }
    B{ 249 2 196 177 74 195 12 131 91 }
    B{ 174 102 159 89 250 38 230 5 }
    B{ 126 22 231 253 118 64 }
    B{ 185 127 20 126 123 35 204 243 43 }
    } compare-checksum-calculations
] unit-test
