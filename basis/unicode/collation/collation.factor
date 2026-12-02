! Copyright (C) 2008 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs combinators
combinators.short-circuit hash-sets hashtables kernel literals
locals math math.bitwise math.order math.parser namespaces
sequences sequences.private sets simple-flat-file splitting
strings unicode.data vectors ;
IN: unicode.collation

<PRIVATE

! Pack each Collation Element (CE) into a single integer:
!   bits 15..30: primary    (16 bits, 0..0xFFFF)
!   bits  6..14: secondary  (9 bits,  0..0x1FF)
!   bits  1..5 : tertiary   (5 bits,  0..0x1F)
!   bit   0    : ignorable? (1 bit,   0 or 1)
: pack-ce ( primary secondary tertiary ignorable? -- ce )
    [ [ 15 shift ] [ 6 shift ] [ 1 shift ] tri* bitor bitor ]
    [ 1 0 ? ] bi* bitor ; inline

: ce-primary ( ce -- n ) -15 shift ; inline
: ce-secondary ( ce -- n ) -6 shift 0x1FF bitand ; inline
: ce-tertiary ( ce -- n ) -1 shift 0x1F bitand ; inline
: ce-ignorable? ( ce -- ? ) 1 bitand zero? not ; inline

: pack-non-ignorable ( primary secondary tertiary -- ce )
    f pack-ce ; inline

:: parse-ce ( string -- ce )
    string rest unclip CHAR: * = :> ign?
    "." split first3 [ hex> ] tri@ ign? pack-ce ;

: parse-weights ( string -- ce/array )
    "]" split but-last [ parse-ce ] map
    dup length 1 = [ first ] when ;

: parse-keys ( string -- chars )
    split-words [ hex> ] "" map-as ;

CONSTANT: ducet-ascii $[ 128 f <array> ]
CONSTANT: ducet-single H{ }
CONSTANT: ducet-contractions H{ }
CONSTANT: contraction-starters HS{ }

:: init-ducet ( -- )
    ducet-single clear-assoc
    ducet-contractions clear-assoc
    contraction-starters clear-set
    "vocab:unicode/allkeys.txt" load-data-file [| row |
        row first parse-keys :> key
        row second parse-weights :> val
        key length 1 = [
            key first :> cp
            cp 128 < [ val cp ducet-ascii set-nth ] when
            val cp ducet-single set-at
        ] [
            val key ducet-contractions set-at
            key first contraction-starters adjoin
        ] if
    ] each ;

init-ducet

: tangut-block? ( char -- ? )
    {
        [ 0x17000 0x187FF between? ]
        [ 0x18D00 0x18D7F between? ]
    } 1|| ; inline

: tangut-components-block? ( char -- ? )
    {
        [ 0x18800 0x18AFF between? ]
        [ 0x18D80 0x18DFF between? ]
    } 1|| ; inline

: nushu-block? ( char -- ? )
    0x1B170 0x1B2FF between? ; inline

: khitan-block? ( char -- ? )
    0x18B00 0x18CFF between? ; inline

: jurchen-block? ( char -- ? )
    0x18E00 0x191DF between? ; inline

: seal-block? ( char -- ? )
    0x3D000 0x3FC3F between? ; inline

! Unicode TR10 - Computing Implicit Weights
: base ( char -- base )
    {
        { [ dup 0x03400 0x04DBF between? ] [ drop 0xFB80 ] } ! Extension A
        { [ dup 0x20000 0x2A6DF between? ] [ drop 0xFB80 ] } ! Extension B
        { [ dup 0x2A700 0x2B73F between? ] [ drop 0xFB80 ] } ! Extension C
        { [ dup 0x2B740 0x2B81E between? ] [ drop 0xFB80 ] } ! Extension D
        { [ dup 0x2B820 0x2CEAD between? ] [ drop 0xFB80 ] } ! Extension E
        { [ dup 0x2CEB0 0x2EBE0 between? ] [ drop 0xFB80 ] } ! Extension F
        { [ dup 0x30000 0x3134A between? ] [ drop 0xFB80 ] } ! Extension G
        { [ dup 0x31350 0x323AF between? ] [ drop 0xFB80 ] } ! Extension H
        { [ dup 0x2EBF0 0x2EE5D between? ] [ drop 0xFB80 ] } ! Extension I
        { [ dup 0x323B0 0x33479 between? ] [ drop 0xFB80 ] } ! Extension J
        { [ dup 0x2F800 0x2FA1D between? ] [ drop 0xFB80 ] } ! CJK Compatibility
        { [ dup 0x04E00 0x09FFF between? ] [ drop 0xFB40 ] } ! CJK
        { [ dup 0x0F900 0x0FAD9 between? over 0xFA6E 0xFA6F between? not and ] [ drop 0xFB40 ] } ! CJK (excluding unassigned FA6E..FA6F)
        [ drop 0xFBC0 ] ! Other / Unassigned
    } cond ;

: implicit-pair ( aaaa bbbb -- ce1 ce2 )
    [ 0x0020 0x0002 pack-non-ignorable ]
    [ 0 0 pack-non-ignorable ] bi* ; inline

: derive-weight-pair ( ch -- ce1 ce2 )
    {
        { [ dup tangut-block? ] [ 0x17000 - 0x8000 bitor 0xFB00 swap implicit-pair ] }
        { [ dup tangut-components-block? ] [ 0x18800 - 0x8000 bitor 0xFB01 swap implicit-pair ] }
        { [ dup nushu-block? ] [ 0x1B170 - 0x8000 bitor 0xFB02 swap implicit-pair ] }
        { [ dup khitan-block? ] [ 0x18B00 - 0x8000 bitor 0xFB03 swap implicit-pair ] }
        { [ dup jurchen-block? ] [ 0x18E00 - 0x8000 bitor 0xFB04 swap implicit-pair ] }
        { [ dup seal-block? ] [ 0x3D000 - 0x8000 bitor 0xFB05 swap implicit-pair ] }
        [ [ [ base ] [ -15 shift ] bi + ] [ 0x7FFF bitand 0x8000 bitor ] bi implicit-pair ]
    } cond ;

: push-ce-or-array ( out val -- )
    dup array? [ swap push-all ] [ swap push ] if ; inline

: push-char-weights ( out ch -- )
    dup 128 < [
        ducet-ascii nth-unsafe push-ce-or-array
    ] [
        dup ducet-single at [
            nip push-ce-or-array
        ] [
            derive-weight-pair [ over push ] bi@ drop
        ] if*
    ] if ; inline

: extend-item ( item ch -- str )
    over integer? [ 2array >string ] [ suffix ] if ; inline

: last-item-ccc ( items -- ccc )
    [ 0 ] [ last dup integer? [ ] [ last ] if combining-class ] if-empty ; inline

:: try-contract ( items cluster-start ch -- combined? )
    cluster-start :> j!
    items length :> n
    f :> found!
    [ found not j n < and ] [
        j items nth :> item
        item integer? [ item contraction-starters in? ] [ t ] if [
            item ch extend-item :> cand
            cand ducet-contractions key? [
                cand j items set-nth
                t found!
            ] when
        ] when
        j 1 + j!
    ] while
    found ;

:: nfd>weights ( str -- weights )
    str length <vector> :> weights
    str dup string? [ aux>> not ] [ drop f ] if [
        str [ weights swap push-char-weights ] each
    ] [
        str length <vector> :> items
        0 :> cluster-start!
        f :> has-starter?!
        str [| ch |
            ch combining-class :> ccc
            ccc zero? [
                ! Starter is blocked iff preceded by a non-starter
                has-starter? [ items last-item-ccc zero? ] [ f ] if
                [ items cluster-start ch try-contract ] [ f ] if [
                    ! combined onto an item in the current cluster
                ] [
                    items length cluster-start!
                    ch contraction-starters in? has-starter?!
                    ch items push
                ] if
            ] [
                ! Non-starter is blocked iff preceded by same combining class
                has-starter? [ items last-item-ccc ccc = not ] [ f ] if
                [ items cluster-start ch try-contract ] [ f ] if [
                    ! combined
                ] [
                    ch contraction-starters in? [ t has-starter?! ] when
                    ch items push
                ] if
            ] if
        ] each
        items [| item |
            item integer? [
                weights item push-char-weights
            ] [
                weights item ducet-contractions at push-ce-or-array
            ] if
        ] each
    ] if
    weights ;

! U+FFFE has the reserved lowest primary weight 0200, is never
! variable, and gets a minimal unique weight on the identical level.
! https://www.unicode.org/reports/tr10/#Reserved_Weights
CONSTANT: fffe-primary 0x0200

: completely-ignorable? ( ce -- ? )
    -1 shift zero? ; inline

:: filter-ignorable! ( weights -- weights' )
    f :> after-var?!
    weights length <vector> :> out
    weights [| ce |
        ce ce-primary zero? :> zero-p?
        after-var? zero-p? and :> ignore-this?
        ce ce-ignorable? ignore-this? or after-var?!
        ignore-this? ce completely-ignorable? or [
            ce out push
        ] unless
    ] each
    out ;

:: weights>key ( weights max-level -- array )
    weights filter-ignorable! :> filtered
    filtered length max-level * <vector> :> out
    ! Level 1: Primary
    filtered [| ce |
        ce ce-ignorable? [
            ce ce-primary dup zero? [ drop ] [ out push ] if
        ] unless
    ] each
    max-level 1 > [
        0 out push
        ! Level 2: Secondary
        filtered [| ce |
            ce ce-ignorable? [
                ce ce-secondary dup zero? [ drop ] [ out push ] if
            ] unless
        ] each
    ] when
    max-level 2 > [
        0 out push
        ! Level 3: Tertiary
        filtered [| ce |
            ce ce-ignorable? [
                ce ce-tertiary dup zero? [ drop ] [ out push ] if
            ] unless
        ] each
    ] when
    max-level 3 > [
        0 out push
        ! Level 4: Quaternary (Shifted)
        filtered [| ce |
            ce ce-secondary zero? ce ce-tertiary zero? and [
                ce ce-ignorable? [
                    ce ce-primary
                ] [
                    ce ce-primary fffe-primary = 0x0001 0xFFFF ?
                ] if out push
            ] unless
        ] each
    ] when
    out >array ;

PRIVATE>
