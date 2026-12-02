! Copyright (C) 2008, 2010, 2016 Slava Pestov, Alexander Ilin
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.c-types alien.data byte-arrays
byte-vectors checksums checksums.common destructors kernel
locals math namespaces openssl openssl.libcrypto sequences ;
IN: checksums.openssl

ERROR: unknown-digest name ;

TUPLE: openssl-checksum name ;

INSTANCE: openssl-checksum block-checksum

CONSTANT: openssl-md5 T{ openssl-checksum f "md5" }
CONSTANT: openssl-sha1 T{ openssl-checksum f "sha1" }
CONSTANT: openssl-sha224 T{ openssl-checksum f "sha224" }
CONSTANT: openssl-sha256 T{ openssl-checksum f "sha256" }
CONSTANT: openssl-sha384 T{ openssl-checksum f "sha384" }
CONSTANT: openssl-sha512 T{ openssl-checksum f "sha512" }

C: <openssl-checksum> openssl-checksum

<PRIVATE

TUPLE: evp-md-context < disposable handle { block-size integer } ;

: evp-md-ctx-new ( -- ctx )
    ssl-new-api? get-global [ EVP_MD_CTX_new ] [ EVP_MD_CTX_create ] if ;

: evp-md-ctx-free ( ctx -- )
    ssl-new-api? get-global [ EVP_MD_CTX_free ] [ EVP_MD_CTX_destroy ] if ;

: <evp-md-context> ( -- ctx )
    evp-md-ctx-new dup ssl-error
    evp-md-context new-disposable swap >>handle ;

M: evp-md-context dispose*
    dup handle>> [ evp-md-ctx-free ] when*
    f >>handle drop ;

M:: evp-md-context clone ( ctx -- ctx' )
    ctx check-disposed drop
    [
        <evp-md-context> |dispose :> copy
        copy handle>> ctx handle>> EVP_MD_CTX_copy_ex ssl-error
        ctx block-size>> copy block-size<<
        copy
    ] with-destructors ;

: digest-named ( name -- md )
    [ EVP_get_digestbyname ] [ unknown-digest ] ?unless ;

:: set-digest ( name ctx -- )
    name digest-named :> md
    ctx handle>> md f EVP_DigestInit_ex ssl-error
    md evp-md-block-size ctx block-size<< ;

M: openssl-checksum initialize-checksum-state
    maybe-init-ssl [
        name>> <evp-md-context> |dispose [ set-digest ] keep
    ] with-destructors ;

M:: evp-md-context add-checksum-bytes ( ctx data -- ctx )
    ctx check-disposed drop
    data dup byte-array? over byte-vector? or [ >byte-array ] unless :> buf
    ctx handle>> buf buf length EVP_DigestUpdate ssl-error
    ctx ;

M: evp-md-context get-checksum
    check-disposed
    clone [
        handle>>
        { { uchar EVP_MAX_MD_SIZE } uint }
        [ EVP_DigestFinal_ex ssl-error ] with-out-parameters
        memory>byte-array
    ] with-disposal ;

PRIVATE>
