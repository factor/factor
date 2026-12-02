USING: accessors byte-arrays checksums checksums.openssl
combinators.short-circuit destructors hex-strings kernel
namespaces sets system tools.test ;

{
    B{ 201 238 222 100 92 200 182 188 138 255 129 163 115 88 240 136 }
}
[
    "Hello world from the openssl binding" >byte-array
    "md5" <openssl-checksum> checksum-bytes
] unit-test

{
  B{ 63 113 237 255 181 5 152 241 136 181 43 95 160 105 44 87 49 82 115 0 }
}
[
    "Hello world from the openssl binding" >byte-array
    "sha1" <openssl-checksum> checksum-bytes
] unit-test

[
    "Bad checksum test" >byte-array
    "no such checksum" <openssl-checksum>
    checksum-bytes
] [ { [ unknown-digest? ] [ name>> "no such checksum" = ] } 1&& ]
must-fail-with

{ } [ image-path openssl-sha1 checksum-file drop ] unit-test

{ t } [
    disposables get cardinality
    [ B{ } "not-a-digest" <openssl-checksum> checksum-bytes ] must-fail
    disposables get cardinality =
] unit-test

! string and array inputs (previously crashed with no-method underlying>>)
{ "a9993e364706816aba3e25717850c26c9cd0d89d" } [
    "abc" openssl-sha1 checksum-bytes bytes>hex-string
] unit-test
{ "a9993e364706816aba3e25717850c26c9cd0d89d" } [
    { 97 98 99 } openssl-sha1 checksum-bytes bytes>hex-string
] unit-test

! SHA-256 / SHA-384 / SHA-512 constants
{ "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" } [
    "abc" openssl-sha256 checksum-bytes bytes>hex-string
] unit-test
{ "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7" } [
    "abc" openssl-sha384 checksum-bytes bytes>hex-string
] unit-test
{ "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f" } [
    "abc" openssl-sha512 checksum-bytes bytes>hex-string
] unit-test

! Non-destructive get-checksum (idempotent and allows continued streaming)
{ "a9993e364706816aba3e25717850c26c9cd0d89d" "a9993e364706816aba3e25717850c26c9cd0d89d" } [
    openssl-sha1 [
        "abc" add-checksum-bytes
        [ get-checksum bytes>hex-string ] [ get-checksum bytes>hex-string ] bi
    ] with-checksum-state
] unit-test

{ "a9993e364706816aba3e25717850c26c9cd0d89d" } [
    openssl-sha1 [
        "ab" add-checksum-bytes
        dup get-checksum drop
        "c" add-checksum-bytes
        get-checksum bytes>hex-string
    ] with-checksum-state
] unit-test

! check-disposed prevents use-after-free
[
    openssl-sha1 initialize-checksum-state dup dispose
    B{ 97 } add-checksum-bytes
] [ already-disposed? ] must-fail-with

[
    openssl-sha1 initialize-checksum-state dup dispose
    get-checksum
] [ already-disposed? ] must-fail-with

! Zero disposable leaks on normal use
{ t } [
    disposables get cardinality
    "abc" openssl-sha256 checksum-bytes drop
    disposables get cardinality =
] unit-test
