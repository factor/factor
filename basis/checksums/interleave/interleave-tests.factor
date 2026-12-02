! Copyright (C) 2009 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: byte-arrays checksums.interleave checksums.openssl
checksums.sha kernel tools.test ;

{
    B{
        59 155 253 205 75 163 94 115 208 42 227 92 181 19 60 232
        119 65 178 131 210 48 241 230 204 216 30 156 4 215 80 84 93
        206 44 1 18 128 150 153
    }
} [
    B{
        102 83 241 12 26 250 181 76 97 200 37 117 168 74 254 48 216
        170 26 58 150 150 179 24 153 146 191 225 203 127 166 167
    }
    sha1 interleaved-checksum
] unit-test

! seq>2seq / 2seq>seq on odd, even, empty, and byte-array inputs
{ { 1 3 5 } { 2 4 } } [ { 1 2 3 4 5 } seq>2seq ] unit-test
{ B{ 1 3 } B{ 2 4 } } [ B{ 1 2 3 4 } seq>2seq ] unit-test
{ B{ } B{ } } [ B{ } seq>2seq ] unit-test
{ { 1 2 3 4 5 } } [ { 1 3 5 } { 2 4 } 2seq>seq ] unit-test

! Works with OpenSSL digests (previously crashed with no-method underlying>>)
{ t } [
    B{ 1 2 3 4 } dup
    [ sha1 interleaved-checksum ]
    [ openssl-sha1 interleaved-checksum ] bi* =
] unit-test
{ t } [
    B{ } dup
    [ sha1 interleaved-checksum ]
    [ openssl-sha1 interleaved-checksum ] bi* =
] unit-test
