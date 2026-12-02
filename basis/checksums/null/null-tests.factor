USING: byte-arrays checksums checksums.null kernel tools.test ;
QUALIFIED: checksums.null

{ B{ 1 2 3 } } [ B{ 1 2 3 } checksums.null:null checksum-bytes ] unit-test
{ B{ } } [ B{ } checksums.null:null checksum-bytes ] unit-test

! Stateful get-checksum must not alias internal mutable byte-vector
{ B{ 1 2 } B{ 1 2 3 4 } } [
    checksums.null:null [
        B{ 1 2 } add-checksum-bytes
        dup get-checksum
        [ B{ 3 4 } add-checksum-bytes get-checksum ] dip swap
    ] with-checksum-state
] unit-test
