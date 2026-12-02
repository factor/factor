! Copyright (C) 2008 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs byte-arrays combinators
combinators.short-circuit hash-sets interval-maps interval-sets
kernel literals locals math math.bitwise math.order math.parser
math.private namespaces ranges sequences sequences.private sets
simple-flat-file splitting unicode.categories unicode.data
unicode.data.private unicode.normalize.private vectors words ;
IN: unicode.breaks

<PRIVATE

! ============================================================================
! Grapheme cluster breaks (UAX #29)
! ============================================================================

CONSTANT: gOther 0
CONSTANT: gCR 1
CONSTANT: gLF 2
CONSTANT: gControl 3
CONSTANT: gExtend 4
CONSTANT: gZWJ 5
CONSTANT: gRegional_Indicator 6
CONSTANT: gPrepend 7
CONSTANT: gSpacingMark 8
CONSTANT: gL 9
CONSTANT: gV 10
CONSTANT: gT 11
CONSTANT: gLV 12
CONSTANT: gLVT 13

CONSTANT: gExtPict-bit 0x80
CONSTANT: gProp-mask 0x0F

CONSTANT: spacing-mark-exceptions HS{
    0x102B 0x102C 0x1038 0x1062 0x1063 0x1064 0x1067 0x1068 0x1069
    0x106A 0x106B 0x106C 0x106D 0x1083 0x1087 0x1088 0x1089 0x108A
    0x108B 0x108C 0x108F 0x109A 0x109B 0x109C 0x1A61 0x1A63 0x1A64
    0xAA7B 0xAA7D 0x11720 0x11721
}

! Indic_Syllabic_Category = Consonant_Preceding_Repha | Consonant_Prefixed
CONSTANT: indic-prepend-chars HS{
    0x0D4E 0x111C2 0x111C3 0x1193F 0x11941 0x11A3A
    0x11A84 0x11A85 0x11A86 0x11A87 0x11A88 0x11A89
    0x11B60 0x11D46 0x11F02
}

CATEGORY: grapheme-extend-cat Me Mn ;
CATEGORY: grapheme-spacing-cat Mc ;
CATEGORY: grapheme-control-cat Zl Zp Cc Cf Cs ;
CATEGORY: grapheme-cn-cat Cn ;

: parse-hex-range ( str -- lo hi )
    ".." split1 [ dup ] unless* [ hex> ] bi@ ;

:: fill-byte-ranges ( table rows prop-name val -- )
    rows [ second prop-name = ] filter [
        first parse-hex-range [a..b] [ val swap table set-nth-unsafe ] each
    ] each ;

:: or-byte-ranges ( table rows prop-name bit -- )
    rows [ second prop-name = ] filter [
        first parse-hex-range [a..b] [
            dup table nth-unsafe bit bitor swap table set-nth-unsafe
        ] each
    ] each ;

CONSTANT: grapheme-tables $[ 2 f <array> ]

:: init-grapheme-tables ( -- )
    0x110000 <byte-array> :> table
    "vocab:unicode/emoji-data.txt" load-data-file :> emoji-rows
    0 0x10FFFF [a..b] [| cp |
        {
            { [ cp 0x000D = ] [ gCR ] }
            { [ cp 0x000A = ] [ gLF ] }
            { [ cp 0x200D = ] [ gZWJ ] }
            { [ cp 0x200C = ] [ gExtend ] }
            { [ cp "Prepended_Concatenation_Mark" property? cp indic-prepend-chars in? or ] [ gPrepend ] }
            { [ cp grapheme-extend-cat? cp "Other_Grapheme_Extend" property? or ] [ gExtend ] }
            { [ cp grapheme-spacing-cat? cp spacing-mark-exceptions in? not and ] [ gSpacingMark ] }
            { [ cp 0x0E33 = cp 0x0EB3 = or ] [ gSpacingMark ] }
            { [ cp grapheme-control-cat? ] [ gControl ] }
            { [ cp grapheme-cn-cat? cp "Other_Default_Ignorable_Code_Point" property? and ] [ gControl ] }
            { [ cp jamo? ] [
                cp initial? [ gL ] [ cp medial? [ gV ] [ cp final? gT gOther ? ] if ] if
            ] }
            { [ cp hangul? ] [
                cp hangul-base - 28 mod zero? gLV gLVT ?
            ] }
            { [ cp "Regional_Indicator" property? ] [ gRegional_Indicator ] }
            [ gOther ]
        } cond
        dup zero? [ drop ] [ cp table set-nth-unsafe ] if
    ] each
    table emoji-rows "Emoji_Modifier" gExtend fill-byte-ranges
    table emoji-rows "Extended_Pictographic" gExtPict-bit or-byte-ranges
    table build-stage-table :> ( s1 s2 )
    s1 0 grapheme-tables set-nth
    s2 1 grapheme-tables set-nth ;

init-grapheme-tables

: grapheme-byte ( char -- byte )
    0 grapheme-tables nth-unsafe
    1 grapheme-tables nth-unsafe
    stage-lookup ; inline

: grapheme-prop ( char -- prop )
    grapheme-byte gProp-mask fixnum-bitand ; inline

: extended-pictographic? ( char -- ? )
    grapheme-byte gExtPict-bit fixnum-bitand zero? not ; inline

:: grapheme-break-pair? ( prev-prop extpict-state ri-odd? next-prop next-ep? -- break? )
    {
        { [ prev-prop gCR eq? next-prop gLF eq? and ] [ f ] }                  ! GB3
        { [ prev-prop gCR eq? prev-prop gLF eq? or prev-prop gControl eq? or ] [ t ] } ! GB4
        { [ next-prop gCR eq? next-prop gLF eq? or next-prop gControl eq? or ] [ t ] } ! GB5
        { [ prev-prop gL eq? next-prop gL eq? next-prop gV eq? or next-prop gLV eq? or next-prop gLVT eq? or and ] [ f ] } ! GB6
        { [ prev-prop gLV eq? prev-prop gV eq? or next-prop gV eq? next-prop gT eq? or and ] [ f ] } ! GB7
        { [ prev-prop gLVT eq? prev-prop gT eq? or next-prop gT eq? and ] [ f ] } ! GB8
        { [ next-prop gExtend eq? next-prop gZWJ eq? or ] [ f ] }              ! GB9
        { [ next-prop gSpacingMark eq? ] [ f ] }                               ! GB9a
        { [ prev-prop gPrepend eq? ] [ f ] }                                   ! GB9b
        { [ extpict-state 2 eq? next-ep? and ] [ f ] }                         ! GB11
        { [ ri-odd? next-prop gRegional_Indicator eq? and ] [ f ] }            ! GB12, GB13
        [ t ]                                                                  ! GB999
    } cond ; inline

:: next-grapheme-state ( extpict-state ri-odd? next-prop next-ep? -- extpict' ri-odd?' )
    {
        { [ next-ep? ] [ 1 ] }
        { [ extpict-state 1 eq? next-prop gExtend eq? and ] [ 1 ] }
        { [ extpict-state 1 eq? next-prop gZWJ eq? and ] [ 2 ] }
        [ 0 ]
    } cond
    next-prop gRegional_Indicator eq? [ ri-odd? not ] [ f ] if ; inline

! Compute grapheme state immediately AFTER str[idx] (using left context in str).
:: grapheme-state-at ( str idx -- prop extpict ri-odd? )
    idx str nth grapheme-byte :> b
    b gProp-mask fixnum-bitand :> prop
    b gExtPict-bit fixnum-bitand zero? not :> ep?
    {
        { [ ep? ] [ 1 ] }
        { [ prop gExtend eq? prop gZWJ eq? or ] [
            ! Scan backwards over Extend chars to see if preceded by Extended_Pictographic
            idx 1 - str [ grapheme-prop gExtend eq? not ] find-last-from nip
            [ extended-pictographic? [ prop gZWJ eq? 2 1 ? ] [ 0 ] if ] [ 0 ] if*
        ] }
        [ 0 ]
    } cond :> extpict
    prop gRegional_Indicator eq? [
        idx 1 - str [ grapheme-prop gRegional_Indicator eq? not ] find-last-from drop
        [ idx swap - ] [ idx 1 + ] if* odd?
    ] [ f ] if :> ri-odd?
    prop extpict ri-odd? ;

:: grapheme-break-at? ( i str -- ? )
    {
        { [ i 0 <= ] [ t ] }
        { [ i str length >= ] [ t ] }
        [
            str i 1 - grapheme-state-at :> ( prev-prop ep ri-odd? )
            i str nth grapheme-byte :> b
            prev-prop ep ri-odd?
            b gProp-mask fixnum-bitand
            b gExtPict-bit fixnum-bitand zero? not
            grapheme-break-pair?
        ]
    } cond ;

:: (first-grapheme) ( str start -- len )
    str length :> len
    start len >= [ 0 ] [
        str start grapheme-state-at :> ( prop! ep! ri-odd?! )
        start 1 + :> i!
        t :> keep-going!
        [ keep-going i len < and ] [
            i str nth grapheme-byte :> b
            b gProp-mask fixnum-bitand :> np
            b gExtPict-bit fixnum-bitand zero? not :> nep?
            prop ep ri-odd? np nep? grapheme-break-pair? [
                f keep-going!
            ] [
                ep ri-odd? np nep? next-grapheme-state ri-odd?! ep!
                np prop!
                i 1 + i!
            ] if
        ] while
        i start -
    ] if ;

:: (last-grapheme) ( str -- i )
    str length :> len
    len 1 <= [ 0 ] [
        len 1 - :> i!
        [ i 0 > [ i str grapheme-break-at? not ] [ f ] if ] [
            i 1 - i!
        ] while
        i
    ] if ;

:: (>graphemes) ( str -- graphemes )
    str length :> len
    len zero? [ { } ] [
        V{ } clone :> out
        0 str nth grapheme-byte :> b0
        b0 gProp-mask fixnum-bitand :> prop!
        b0 gExtPict-bit fixnum-bitand zero? not :> ep0?
        ep0? 1 0 ? :> ep!
        prop gRegional_Indicator eq? :> ri-odd?!
        0 :> start!
        1 :> i!
        [ i len < ] [
            i str nth grapheme-byte :> b
            b gProp-mask fixnum-bitand :> np
            b gExtPict-bit fixnum-bitand zero? not :> nep?
            prop ep ri-odd? np nep? grapheme-break-pair? [
                start i str <slice> out push
                i start!
            ] when
            ep ri-odd? np nep? next-grapheme-state ri-odd?! ep!
            np prop!
            i 1 + i!
        ] while
        start len str <slice> out push
        out >array
    ] if ;

:: (count-graphemes) ( str -- n )
    str length :> len
    len zero? [ 0 ] [
        1 :> count!
        0 str nth grapheme-byte :> b0
        b0 gProp-mask fixnum-bitand :> prop!
        b0 gExtPict-bit fixnum-bitand zero? not 1 0 ? :> ep!
        prop gRegional_Indicator eq? :> ri-odd?!
        1 :> i!
        [ i len < ] [
            i str nth grapheme-byte :> b
            b gProp-mask fixnum-bitand :> np
            b gExtPict-bit fixnum-bitand zero? not :> nep?
            prop ep ri-odd? np nep? grapheme-break-pair? [
                count 1 + count!
            ] when
            ep ri-odd? np nep? next-grapheme-state ri-odd?! ep!
            np prop!
            i 1 + i!
        ] while
        count
    ] if ;

! ============================================================================
! Word breaks (UAX #29)
! ============================================================================

<<
CONSTANT: wOther 0
CONSTANT: wCR 1
CONSTANT: wLF 2
CONSTANT: wNewline 3
CONSTANT: wExtend 4
CONSTANT: wZWJ 5
CONSTANT: wRegional_Indicator 6
CONSTANT: wFormat 7
CONSTANT: wKatakana 8
CONSTANT: wHebrew_Letter 9
CONSTANT: wALetter 10
CONSTANT: wSingle_Quote 11
CONSTANT: wDouble_Quote 12
CONSTANT: wMidNumLet 13
CONSTANT: wMidLetter 14
CONSTANT: wMidNum 15
CONSTANT: wNumeric 16
CONSTANT: wExtendNumLet 17
CONSTANT: wWSegSpace 18
CONSTANT: unicode-words 19
>>

: word-prop-name>id ( name -- id )
    {
        { "Other" [ wOther ] }
        { "CR" [ wCR ] }
        { "LF" [ wLF ] }
        { "Newline" [ wNewline ] }
        { "Extend" [ wExtend ] }
        { "ZWJ" [ wZWJ ] }
        { "Regional_Indicator" [ wRegional_Indicator ] }
        { "Format" [ wFormat ] }
        { "Katakana" [ wKatakana ] }
        { "Hebrew_Letter" [ wHebrew_Letter ] }
        { "ALetter" [ wALetter ] }
        { "Single_Quote" [ wSingle_Quote ] }
        { "Double_Quote" [ wDouble_Quote ] }
        { "MidNumLet" [ wMidNumLet ] }
        { "MidLetter" [ wMidLetter ] }
        { "MidNum" [ wMidNum ] }
        { "Numeric" [ wNumeric ] }
        { "ExtendNumLet" [ wExtendNumLet ] }
        { "WSegSpace" [ wWSegSpace ] }
        [ drop wOther ]
    } case ;

CONSTANT: word-tables $[ 2 f <array> ]

:: init-word-tables ( -- )
    0x110000 <byte-array> :> table
    "vocab:unicode/WordBreakProperty.txt" load-data-file [| row |
        row second word-prop-name>id :> pid
        row first parse-hex-range [a..b] [ pid swap table set-nth-unsafe ] each
    ] each
    table build-stage-table :> ( s1 s2 )
    s1 0 word-tables set-nth
    s2 1 word-tables set-nth ;

init-word-tables

: word-break-prop ( char -- word-break-prop )
    0 word-tables nth-unsafe
    1 word-tables nth-unsafe
    stage-lookup ; inline

<<
: init-table ( size -- table )
    dup [ f <array> ] curry replicate ;

SYMBOL: table

: eval-seq ( seq -- seq )
    [ dup word? [ execute( -- x ) ] when ] map ;

: (set-table) ( class1 class2 val -- )
    [ table get nth ] dip '[ _ or ] change-nth ;

: set-table ( classes1 classes2 val -- )
    [ [ eval-seq ] bi@ ] dip
    [ [ (set-table) ] curry with each ] 2curry each ;

: connect ( class1 class2 -- ) 1 set-table ;
: disconnect ( class1 class2 -- ) 0 set-table ;

SYMBOL: check-AHletter-before
SYMBOL: check-AHletter-after
SYMBOL: check-Hebrew-letter-before
SYMBOL: check-Hebrew-letter-after
SYMBOL: check-number-before
SYMBOL: check-number-after
SYMBOL: check-RI-pair

: make-word-table ( -- )
    { wCR } { wLF } connect                                                   ! WB3
    { wNewline wCR wLF } unicode-words <iota> disconnect                      ! WB3a
    unicode-words <iota> { wNewline wCR wLF } disconnect                      ! WB3b
    { wALetter wHebrew_Letter } { wALetter wHebrew_Letter } connect           ! WB5
    { wHebrew_Letter } { wSingle_Quote } connect                              ! WB7a (must precede WB6)
    { wALetter wHebrew_Letter } { wMidLetter wMidNumLet wSingle_Quote }
        check-AHletter-after set-table                                        ! WB6
    { wMidLetter wMidNumLet wSingle_Quote } { wALetter wHebrew_Letter }
        check-AHletter-before set-table                                       ! WB7
    { wHebrew_Letter } { wDouble_Quote } check-Hebrew-letter-after set-table  ! WB7b
    { wDouble_Quote } { wHebrew_Letter } check-Hebrew-letter-before set-table ! WB7c
    { wNumeric } { wNumeric } connect                                         ! WB8
    { wALetter wHebrew_Letter } { wNumeric } connect                          ! WB9
    { wNumeric } { wALetter wHebrew_Letter } connect                          ! WB10
    { wMidNum wMidNumLet wSingle_Quote } { wNumeric }
        check-number-before set-table                                         ! WB11
    { wNumeric } { wMidNum wMidNumLet wSingle_Quote }
        check-number-after set-table                                          ! WB12
    { wKatakana } { wKatakana } connect                                       ! WB13
    { wALetter wHebrew_Letter wNumeric wKatakana wExtendNumLet }
        { wExtendNumLet } connect                                             ! WB13a
    { wExtendNumLet }
        { wALetter wHebrew_Letter wNumeric wKatakana } connect                ! WB13b
    { wRegional_Indicator } { wRegional_Indicator } check-RI-pair set-table ; ! WB15, WB16

: finish-word-table ( -- table )
    table get [
        [ { { 0 [ f ] } { 1 [ t ] } [ ] } case ] map
    ] map ;
>>

CONSTANT: word-table $[
    unicode-words init-table table
    [ make-word-table finish-word-table ] with-variable
]

: word-table-nth ( class1 class2 -- entry )
    word-table nth nth ; inline

: (wb-ignored?) ( class -- ? )
    dup wExtend eq? [ drop t ] [ dup wFormat eq? [ drop t ] [ wZWJ eq? ] if ] if ; inline

: wb-ignored? ( ch -- ? )
    word-break-prop (wb-ignored?) ; inline

: (wb-newline?) ( class -- ? )
    dup wCR eq? [ drop t ] [ dup wLF eq? [ drop t ] [ wNewline eq? ] if ] if ; inline

: (walk-up) ( str i -- j/f )
    swap [ wb-ignored? not ] find-from drop ;

: (walk-down) ( str i -- j/f )
    swap [ wb-ignored? not ] find-last-from drop ;

! Given boundary index i (testing break between i-1 and i):
! walk-after finds the first non-ignored char strictly after i (for WB6/7b/12).
: walk-after ( str i -- j/f )
    1 + (walk-up) ;

! walk-before-prev finds the first non-ignored char before the effective prev char (for WB7/7c/11).
: walk-before-prev ( str i -- j/f )
    1 - dupd (walk-down) [ 1 - (walk-down) ] [ drop f ] if* ;

:: property-not= ( str j property -- ? )
    j [
        j str ?nth [ word-break-prop property = not ] [ t ] if*
    ] [ t ] if ;

:: count-preceding-ri ( str i -- count )
    0 :> cnt!
    i 1 - :> k!
    t :> keep-going!
    [ keep-going k 0 >= and ] [
        k str nth word-break-prop :> p
        {
            { [ p wRegional_Indicator eq? ] [ cnt 1 + cnt! k 1 - k! ] }
            { [ p (wb-ignored?) ] [ k 1 - k! ] }
            [ f keep-going! ]
        } cond
    ] while
    cnt ;

:: eval-word-rule ( str i entry -- break? )
    entry {
        { t [ f ] }
        { f [ t ] }
        { check-AHletter-after [
            str i walk-after :> j
            str j wALetter property-not=
            str j wHebrew_Letter property-not= and
        ] }
        { check-AHletter-before [
            str i walk-before-prev :> j
            str j wALetter property-not=
            str j wHebrew_Letter property-not= and
        ] }
        { check-Hebrew-letter-after [
            str i walk-after :> j
            str j wHebrew_Letter property-not=
        ] }
        { check-Hebrew-letter-before [
            str i walk-before-prev :> j
            str j wHebrew_Letter property-not=
        ] }
        { check-number-after [
            str i walk-after :> j
            str j wNumeric property-not=
        ] }
        { check-number-before [
            str i walk-before-prev :> j
            str j wNumeric property-not=
        ] }
        { check-RI-pair [
            str i count-preceding-ri even?
        ] }
    } case ;

! Step word-break state from boundary i-1 to i (where str[i] is new-char).
! Tracks raw-prev (class of str[i-1]) and eff-prev (WB4 effective class).
:: word-step ( eff-prev raw-prev new-char i str -- eff' raw' break? )
    new-char word-break-prop :> new-class
    {
        ! WB3: CR x LF
        { [ raw-prev wCR eq? new-class wLF eq? and ] [ new-class new-class f ] }
        ! WB3a: (Newline | CR | LF) ÷
        { [ raw-prev (wb-newline?) ] [ new-class new-class t ] }
        ! WB3b: ÷ (Newline | CR | LF)
        { [ new-class (wb-newline?) ] [ new-class new-class t ] }
        ! WB3c: ZWJ x Extended_Pictographic
        { [ raw-prev wZWJ eq? new-char extended-pictographic? and ] [
            new-class (wb-ignored?) [ eff-prev ] [ new-class ] if
            new-class f
        ] }
        ! WB3d: WSegSpace x WSegSpace (only when immediately adjacent, before WB4)
        { [ raw-prev wWSegSpace eq? new-class wWSegSpace eq? and ] [ new-class new-class f ] }
        ! WB4: X (Extend | Format | ZWJ)* -> X
        { [ new-class (wb-ignored?) ] [ eff-prev new-class f ] }
        ! Remaining rules WB5..WB16 via effective prev class
        [
            new-class new-class
            str i eff-prev new-class word-table-nth eval-word-rule
        ]
    } cond ;

! Compute ( eff-prev raw-prev ) immediately after str[idx].
:: word-state-at ( str idx -- eff-prev raw-prev )
    idx str nth word-break-prop :> raw-prev
    raw-prev (wb-ignored?) [
        idx 1 - str [ wb-ignored? not ] find-last-from nip [
            word-break-prop dup (wb-newline?) [ drop raw-prev ] when
        ] [ raw-prev ] if*
    ] [ raw-prev ] if
    raw-prev ;

:: (word-break-at?) ( i str -- ? )
    {
        { [ i 0 <= ] [ t ] }
        { [ i str length >= ] [ t ] }
        [
            str i 1 - word-state-at
            i str nth i str word-step 2nip
        ]
    } cond ;

:: (first-word-from) ( start str -- i )
    str length :> len
    start len >= [ len ] [
        str start word-state-at :> ( eff! raw! )
        start 1 + :> i!
        t :> keep-going!
        [ keep-going i len < and ] [
            eff raw i str nth i str word-step [
                2drop f keep-going!
            ] [
                raw! eff! i 1 + i!
            ] if
        ] while
        i
    ] if ;

:: (>words) ( str -- words )
    str length :> len
    len zero? [ { } ] [
        V{ } clone :> out
        0 str nth word-break-prop :> p0
        p0 :> eff!
        p0 :> raw!
        0 :> start!
        1 :> i!
        [ i len < ] [
            eff raw i str nth i str word-step [
                start i str <slice> out push
                i start!
            ] when
            raw! eff!
            i 1 + i!
        ] while
        start len str <slice> out push
        out >array
    ] if ;

PRIVATE>
