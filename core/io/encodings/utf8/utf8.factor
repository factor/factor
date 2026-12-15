! Copyright (C) 2006, 2008 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors byte-arrays combinators io io.encodings
io.encodings.private kernel kernel.private math math.order math.private
sequences sequences.private strings strings.private ;
IN: io.encodings.utf8

! Decoding UTF-8

SINGLETON: utf8

<PRIVATE

: starts-2? ( char -- ? )
    dup [ -6 shift 0b10 number= ] when ; inline

: append-nums ( stream byte -- stream char )
    dup replacement-char eq? [
        over stream-read1 dup starts-2?
        [ [ 6 shift ] dip 0b111111 bitand bitor ]
        [ 2drop replacement-char ] if
    ] unless ; inline

: minimum-code-point ( char minimum -- char )
    over > [ drop replacement-char ] when ; inline

: maximum-code-point ( char maximum -- char )
    over < [ drop replacement-char ] when ; inline

: reject-surrogates ( char -- char )
    dup 0xD800 0xDFFF between? [ drop replacement-char ] when ; inline

: double ( stream byte -- stream char )
    0b11111 bitand append-nums
    0x80 minimum-code-point ; inline

: triple ( stream byte -- stream char )
    0b1111 bitand append-nums append-nums
    0x800 minimum-code-point
    reject-surrogates ; inline

: quadruple ( stream byte -- stream char )
    0b111 bitand append-nums append-nums append-nums
    0x10000 minimum-code-point
    0x10FFFF maximum-code-point ; inline

: begin-utf8 ( stream byte -- stream char )
    dup 127 > [
        {
            { [ dup -5 shift 0b110 = ] [ double ] }
            { [ dup -4 shift 0b1110 = ] [ triple ] }
            { [ dup -3 shift 0b11110 = ] [ quadruple ] }
            [ drop replacement-char ]
        } cond
    ] when ; inline

: decode-utf8 ( stream -- char/f )
    dup stream-read1 dup [ begin-utf8 ] when nip ; inline

: next-utf8-byte ( i ba -- i' byte/f )
    2dup length fixnum< [
        [ drop 1 fixnum+fast ] [ nth-unsafe ] 2bi
    ] [
        drop f
    ] if ; inline

: append-utf8-byte ( ba i char -- ba i' char' )
    dup replacement-char eq? [
        [ over next-utf8-byte ] dip swap
        dup starts-2? [
            [ 6 fixnum-shift-fast ] dip 0b111111 fixnum-bitand fixnum-bitor
        ] [
            2drop replacement-char
        ] if
    ] unless ; inline

: utf8-bytes-double ( ba i byte -- ba i' char )
    0b11111 fixnum-bitand append-utf8-byte
    0x80 minimum-code-point ; inline

: utf8-bytes-triple ( ba i byte -- ba i' char )
    0b1111 fixnum-bitand append-utf8-byte append-utf8-byte
    0x800 minimum-code-point
    reject-surrogates ; inline

: utf8-bytes-quadruple ( ba i byte -- ba i' char )
    0b111 fixnum-bitand append-utf8-byte append-utf8-byte append-utf8-byte
    0x10000 minimum-code-point
    0x10FFFF maximum-code-point ; inline

: utf8-bytes-char ( ba i byte -- ba i' char )
    dup 127 fixnum> [
        {
            { [ dup -5 fixnum-shift-fast 0b110 eq? ] [ utf8-bytes-double ] }
            { [ dup -4 fixnum-shift-fast 0b1110 eq? ] [ utf8-bytes-triple ] }
            { [ dup -3 fixnum-shift-fast 0b11110 eq? ] [ utf8-bytes-quadruple ] }
            [ drop replacement-char ]
        } cond
    ] when ; inline

: (utf8-decode-tail) ( str j ba i -- j' )
    over next-utf8-byte [
        utf8-bytes-char -rot
        [ rot swapd [ set-string-nth ] 2keep swap 1 fixnum+fast ] 2dip
        (utf8-decode-tail)
    ] [ 2drop nip ] if* ; inline recursive

: utf8-ascii-prefix ( n ba str -- i/f )
    '[
        dup _ nth-unsafe dup 127 fixnum<=
        [ swap _ set-string-nth-fast f ]
        [ 2drop t ] if
    ] find-integer ; inline

: utf8-bytes>string ( byte-array -- string )
    { byte-array } declare
    dup length 0 <string>
    2dup [ dup length swap ] dip utf8-ascii-prefix [
        over [ [ swap ] dip dup -rot (utf8-decode-tail) ] dip resize-string
    ] [ nip ] if*
    dup reset-string-hashcode ;

M: utf8 decode-char
    drop decode-utf8 ; inline

M: utf8 decode-until
    pick all-ascii-seps? [
        drop stream-read-until
        [ dup [ B{ } like utf8-bytes>string ] when ] dip
    ] [
        (decode-until)
    ] if ;

M: utf8 decode-contents
    drop stream-contents* dup [ B{ } like utf8-bytes>string ] [ drop "" ] if ;

! Encoding UTF-8

: encoded ( stream char -- )
    0b111111 bitand 0b10000000 bitor swap stream-write1 ; inline

: char>utf8 ( char stream -- )
    over 127 <= [ stream-write1 ] [
        swap {
            { [ dup -11 shift zero? ] [
                2dup -6 shift 0b11000000 bitor swap stream-write1
                encoded
            ] }
            { [ dup -16 shift zero? ] [
                2dup -12 shift 0b11100000 bitor swap stream-write1
                2dup -6 shift encoded
                encoded
            ] }
            [
                2dup -18 shift 0b11110000 bitor swap stream-write1
                2dup -12 shift encoded
                2dup -6 shift encoded
                encoded
            ]
        } cond
    ] if ; inline

M: utf8 encode-char
    drop char>utf8 ;

: put-utf8-byte ( ba j byte -- ba j' )
    2over swap set-nth-unsafe 1 fixnum+fast ; inline

: string>utf8-bytes ( string -- byte-array )
    { string } declare
    dup length 4 fixnum*fast (byte-array)
    0 rot [
        dup 127 fixnum<= [
            put-utf8-byte
        ] [
            dup 0x7FF fixnum<= [
                dup [ -6 fixnum-shift-fast 0b11000000 fixnum-bitor put-utf8-byte ] dip
                0b111111 fixnum-bitand 0b10000000 fixnum-bitor put-utf8-byte
            ] [
                dup 0xFFFF fixnum<= [
                    dup [ -12 fixnum-shift-fast 0b11100000 fixnum-bitor put-utf8-byte ] dip
                    dup [ -6 fixnum-shift-fast 0b111111 fixnum-bitand 0b10000000 fixnum-bitor put-utf8-byte ] dip
                    0b111111 fixnum-bitand 0b10000000 fixnum-bitor put-utf8-byte
                ] [
                    dup [ -18 fixnum-shift-fast 0b11110000 fixnum-bitor put-utf8-byte ] dip
                    dup [ -12 fixnum-shift-fast 0b111111 fixnum-bitand 0b10000000 fixnum-bitor put-utf8-byte ] dip
                    dup [ -6 fixnum-shift-fast 0b111111 fixnum-bitand 0b10000000 fixnum-bitor put-utf8-byte ] dip
                    0b111111 fixnum-bitand 0b10000000 fixnum-bitor put-utf8-byte
                ] if
            ] if
        ] if
    ] each
    swap resize-byte-array ;

GENERIC#: encode-string-utf8 1 ( string stream -- )

M: object encode-string-utf8
    [ char>utf8 ] curry each ; inline

M: string encode-string-utf8
    over aux>>
    [ [ string>utf8-bytes ] dip stream-write ]
    [ [ string>byte-array-fast ] dip stream-write ] if ; inline

M: utf8 encode-string drop encode-string-utf8 ;

PRIVATE>

: code-point-length ( n -- x )
    [ 1 ] [
        log2 {
            { [ dup 0 6 between? ] [ 1 ] }
            { [ dup 7 10 between? ] [ 2 ] }
            { [ dup 11 15 between? ] [ 3 ] }
            { [ dup 16 20 between? ] [ 4 ] }
        } cond nip
    ] if-zero ;

: code-point-offsets ( string -- indices )
    0 [ code-point-length + ] accumulate swap suffix ;

: utf8-index> ( n string -- n' )
    code-point-offsets [ <= ] with find drop ;

: >utf8-index ( n string -- n' )
    code-point-offsets nth ;

TUPLE: utf8-bom bom? ;

: utf8-bom ( -- utf8-bom ) f \ utf8-bom boa ;

M: utf8-bom <decoder>
    clone f decoder boa ;

M:: utf8-bom decode-char ( stream encoding -- char/f )
    stream utf8 decode-char encoding bom?>> [
        t encoding bom?<< dup 0xfeff = [
            drop stream utf8 decode-char
        ] when
    ] unless ;

M: utf8-bom <encoder>
    drop B{ 0xef 0xbb 0xbf } over stream-write utf8 <encoder> ;
