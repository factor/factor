! Copyright (C) 2008 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors byte-arrays checksums crypto.utils destructors
io.encodings.binary io.files kernel locals math math.vectors
sequences ;
IN: checksums.hmac

SLOT: block-size

<PRIVATE

: opad ( checksum-state -- seq ) block-size>> 0x5c <repetition> ;

: ipad ( checksum-state -- seq ) block-size>> 0x36 <repetition> ;

:: init-key ( checksum key checksum-state -- o i )
    checksum-state block-size>> :> bs
    key >byte-array :> key-bytes
    bs key-bytes length <
    [ key-bytes checksum checksum-bytes ] [ key-bytes ] if
    bs 0 pad-tail >byte-array
    [ checksum-state opad vbitxor ]
    [ checksum-state ipad vbitxor ] bi ;

PRIVATE>

:: hmac-stream ( stream key checksum -- value )
    checksum [| inner |
        checksum key inner init-key :> ( Ko Ki )
        inner Ki add-checksum-bytes
        stream add-checksum-stream get-checksum :> inner-hash
        checksum [| outer |
            outer Ko add-checksum-bytes
            inner-hash add-checksum-bytes
            get-checksum
        ] with-checksum-state
    ] with-checksum-state ;

: hmac-file ( path key checksum -- value )
    [ binary <file-reader> ] 2dip '[ _ _ hmac-stream ] with-disposal ;

:: hmac-bytes ( seq key checksum -- value )
    checksum [| inner |
        checksum key inner init-key :> ( Ko Ki )
        inner Ki add-checksum-bytes
        seq add-checksum-bytes get-checksum :> inner-hash
        checksum [| outer |
            outer Ko add-checksum-bytes
            inner-hash add-checksum-bytes
            get-checksum
        ] with-checksum-state
    ] with-checksum-state ;

: hmac-verify ( seq key checksum expected -- ? )
    [ hmac-bytes ] dip constant-time= ;
