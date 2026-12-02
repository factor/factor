! Copyright (C) 2008, 2009 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays ascii assocs byte-arrays combinators
combinators.short-circuit grouping hash-sets hashtables
interval-sets io.encodings.utf8 io.files kernel kernel.private
literals locals make math math.bitwise math.order math.parser
math.private namespaces ranges sequences sequences.private sets
simple-flat-file sorting splitting strings.parser ;
IN: unicode.data

! For non-existent characters, use Cn
CONSTANT: categories {
    "Cn"
    "Lu" "Ll" "Lt" "Lm" "Lo"
    "Mn" "Mc" "Me"
    "Nd" "Nl" "No"
    "Pc" "Pd" "Ps" "Pe" "Pi" "Pf" "Po"
    "Sm" "Sc" "Sk" "So"
    "Zs" "Zl" "Zp"
    "Cc" "Cf" "Cs" "Co"
}

TUPLE: code-point lower title upper ;

C: <code-point> code-point

<PRIVATE

: >2ch ( a b -- c ) [ 21 shift ] dip + ; inline
: 2ch> ( c -- a b ) [ -21 shift ] [ 21 on-bits mask ] bi ; inline

MEMO: categories-map ( -- hashtable )
    categories H{ } zip-index-as ;

:: build-stage-table ( full-bytes -- stage1 stage2 )
    H{ } clone :> seen
    V{ } clone :> blocks
    full-bytes 256 <groups> [| grp |
        grp >byte-array :> blk
        blk seen at [
            ! reuse existing block index
        ] [
            blocks length :> idx
            idx blk seen set-at
            blk blocks push
            idx
        ] if*
    ] B{ } map-as :> stage1
    blocks length 256 > [ "stage1 table overflow" throw ] when
    stage1 blocks concat >byte-array ;

:: stage-lookup ( char stage1 stage2 -- n )
    char fixnum? [
        char { fixnum } declare :> c
        c 0 fixnum>= c 0x10FFFF fixnum<= and [
            c -8 fixnum-shift-fast stage1 { byte-array } declare nth-unsafe
            8 fixnum-shift-fast
            c 0xFF fixnum-bitand fixnum-bitor
            stage2 { byte-array } declare nth-unsafe
        ] [ 0 ] if
    ] [ 0 ] if ; inline

! Loading data from UnicodeData.txt

: load-unicode-data ( -- data )
    "vocab:unicode/UnicodeData.txt" load-data-file ;

: (process-data) ( index data -- newdata )
    [ [ nth ] keep first swap ] with map>alist
    [ [ hex> ] dip ] assoc-map ;

: process-data ( index data -- hash )
    (process-data) [ hex> ] assoc-map [ nip ] H{ } assoc-filter-as ;

: (chain-decomposed) ( hash value -- newvalue )
    [
        2dup of or?
        [ (chain-decomposed) ] [ 1array nip ] if
    ] with map concat ;

: chain-decomposed ( hash -- newhash )
    dup [ swap (chain-decomposed) ] curry assoc-map ;

: first* ( seq -- ? )
    second { [ empty? ] [ first ] } 1|| ;

: (process-decomposed) ( data -- alist )
    5 swap (process-data)
    [ split-words [ hex> ] map ] assoc-map ;

: exclusions-file ( -- filename )
    "vocab:unicode/CompositionExclusions.txt" ;

: exclusions ( -- set )
    exclusions-file utf8 file-lines
    [ "#" split1 drop [ ascii:blank? ] trim-tail hex> ] map
    sift ;

: unique ( seq -- assoc )
    [ dup ] H{ } map>assoc ;

: remove-exclusions ( alist -- alist )
    exclusions unique assoc-diff ;

:: process-combining ( data -- stage1 stage2 )
    0x110000 <byte-array> :> table
    data [| row |
        row 3 swap nth string>number :> ccc
        ccc zero? [
            ccc row first hex> table set-nth-unsafe
        ] unless
    ] each
    table build-stage-table ;

:: process-canonical ( data class-s1 class-s2 -- combine-hash canonical-hash )
    data (process-decomposed) [ first* ] filter
    [
        [ second length 2 = ] filter
        remove-exclusions
        ! Full_Composition_Exclusion section 4: exclude non-starter decompositions
        [
            [ first class-s1 class-s2 stage-lookup zero? ]
            [ second first class-s1 class-s2 stage-lookup zero? ] bi and
        ] filter
        [ first2 >2ch swap ] H{ } assoc-map-as
    ] [ >hashtable chain-decomposed ] bi ;

:: process-compatibility ( data canonical-hash -- hash )
    data (process-decomposed)
    [ dup first* [ first2 rest 2array ] unless ] map
    [ second empty? ] reject
    >hashtable chain-decomposed
    [ swap canonical-hash at = ] assoc-reject ;

:: process-category ( data -- stage1 stage2 )
    0x110000 <byte-array> :> table
    f :> range-start!
    f :> range-cat!
    data [| row |
        row first hex> :> cp
        row second :> name
        row third categories-map at :> cat
        {
            { [ ", First>" name tail? ] [
                cp range-start!
                cat range-cat!
            ] }
            { [ ", Last>" name tail? ] [
                range-start cp [a..b] [
                    range-cat swap table set-nth-unsafe
                ] each
                f range-start!
            ] }
            [ cat cp table set-nth-unsafe ]
        } cond
    ] each
    table build-stage-table ;

: synthetic-name? ( name -- ? )
    {
        [ "<control>" = ]
        [ ", First>" tail? ]
        [ ", Last>" tail? ]
    } 1|| ;

: normalize-unicode-name ( name -- name' )
    >lower H{ { CHAR: \s CHAR: - } } substitute ;

: process-names ( data -- names-hash )
    1 swap (process-data)
    [ nip synthetic-name? ] assoc-reject
    [ normalize-unicode-name swap ] H{ } assoc-map-as ;

: multihex ( hexstring -- string )
    split-words [ hex> ] map sift ;

: set-code-point ( seq -- )
    4 head [ multihex ] map first4
    <code-point> swap first ,, ;

! Extra properties {{[a,b],prop}}
: parse-properties ( -- assoc )
    "vocab:unicode/PropList.txt" load-data-file [
        [
            ".." split1 [ dup ] unless*
            [ hex> ] bi@ 2array
        ] dip
    ] assoc-map ;

: properties>intervals ( properties -- assoc[str,interval] )
    dup values members [ f ] H{ } map>assoc
    [ [ push-at ] curry assoc-each ] keep
    [ <interval-set> ] assoc-map ;

: load-properties ( -- assoc )
    parse-properties properties>intervals ;

! Special casing data
: load-special-casing ( -- special-casing )
    "vocab:unicode/SpecialCasing.txt" load-data-file
    [ length 5 = ] filter
    [ [ set-code-point ] each ] H{ } make ;

CONSTANT: simple-lower H{ }
CONSTANT: simple-upper H{ }
CONSTANT: simple-title H{ }
CONSTANT: canonical-map H{ }
CONSTANT: combine-map H{ }
CONSTANT: combine-second-starters HS{ }
CONSTANT: compatibility-map H{ }
CONSTANT: class-tables $[ 2 f <array> ]
CONSTANT: category-tables $[ 2 f <array> ]
CONSTANT: special-casing H{ }
CONSTANT: properties H{ }

PRIVATE>

CONSTANT: name-map H{ }

<PRIVATE

:: init-unicode-data ( -- )
    load-unicode-data :> data
    name-map [ clear-assoc ] [ data process-names assoc-union! drop ] bi
    simple-lower [ clear-assoc ] [ 13 data process-data assoc-union! drop ] bi
    12 data process-data :> upper
    simple-upper [ clear-assoc ] [ upper assoc-union! drop ] bi
    simple-title [ clear-assoc ] [ upper 14 data process-data assoc-union assoc-union! drop ] bi
    data process-combining :> ( cs1 cs2 )
    cs1 0 class-tables set-nth
    cs2 1 class-tables set-nth
    data cs1 cs2 process-canonical :> ( comb canon )
    combine-map [ clear-assoc ] [ comb assoc-union! drop ] bi
    canonical-map [ clear-assoc ] [ canon assoc-union! drop ] bi
    combine-second-starters [ clear-set ] [
        comb keys [ 2ch> nip ] map
        [ cs1 cs2 stage-lookup zero? ] filter
        [ swap adjoin ] with each
    ] bi
    compatibility-map [ clear-assoc ] [ data canon process-compatibility assoc-union! drop ] bi
    data process-category :> ( cats1 cats2 )
    cats1 0 category-tables set-nth
    cats2 1 category-tables set-nth
    special-casing [ clear-assoc ] [ load-special-casing assoc-union! drop ] bi
    properties [ clear-assoc ] [ load-properties assoc-union! drop ] bi ;

init-unicode-data

PRIVATE>

: canonical-entry ( char -- seq ) canonical-map at ; inline
: compatibility-entry ( char -- seq )
    dup compatibility-map at [ nip ] [ canonical-map at ] if* ; inline
: combine-chars ( a b -- char/f ) >2ch combine-map at ; inline
: combining-class ( char -- n )
    0 class-tables nth-unsafe
    1 class-tables nth-unsafe
    stage-lookup ; inline
: non-starter? ( char -- ? ) combining-class zero? not ; inline
: combine-second-starter? ( char -- ? ) combine-second-starters in? ; inline
: property ( property -- interval-set ) properties at ; foldable
: property? ( char property -- ? ) property interval-in? ; inline
: special-case ( ch -- casing-tuple ) special-casing at ; inline

: category-num ( char -- n )
    0 category-tables nth-unsafe
    1 category-tables nth-unsafe
    stage-lookup ; inline

: category ( char -- category )
    category-num categories nth ;

<PRIVATE

! Algorithmic Unicode names (Unicode Standard Ch. 4.8 NR1 / NR2)

CONSTANT: hangul-l-names {
    "g" "gg" "n" "d" "dd" "r" "m" "b" "bb" "s"
    "ss" "" "j" "jj" "c" "k" "t" "p" "h"
}

CONSTANT: hangul-v-names {
    "a" "ae" "ya" "yae" "eo" "e" "yeo" "ye" "o" "wa"
    "wae" "oe" "yo" "u" "weo" "we" "wi" "yu" "eu" "yi" "i"
}

CONSTANT: hangul-t-names {
    "" "g" "gg" "gs" "n" "nj" "nh" "d" "l" "lg"
    "lm" "lb" "ls" "lt" "lp" "lh" "m" "b" "bs" "s"
    "ss" "ng" "j" "c" "k" "t" "p" "h"
}

! Sorted by descending length for longest-prefix matching
MEMO: hangul-l-prefixes ( -- alist )
    hangul-l-names [ swap 2array ] map-index
    [ [ second length ] compare ] sort-with reverse ;

MEMO: hangul-v-prefixes ( -- alist )
    hangul-v-names [ swap 2array ] map-index
    [ [ second length ] compare ] sort-with reverse ;

MEMO: hangul-t-indices ( -- hashtable )
    hangul-t-names H{ } zip-index-as ;

: hangul-syllable>name ( ch -- name )
    "hangul-syllable-" swap 0xAC00 -
    [ 588 /i hangul-l-names nth ]
    [ 588 mod 28 /i hangul-v-names nth ]
    [ 28 mod hangul-t-names nth ] tri
    3append append ;

:: match-jamo-prefix ( str prefixes -- rest/f idx/f )
    prefixes [ second str swap head? ] find nip [
        first2 :> ( idx pref )
        str pref length tail idx
    ] [ f f ] if* ;

:: name>hangul-syllable ( suffix -- ch/f )
    suffix hangul-l-prefixes match-jamo-prefix :> ( after-l l )
    l [
        after-l hangul-v-prefixes match-jamo-prefix :> ( after-v v )
        v [
            after-v hangul-t-indices at [| t-idx |
                l 588 * v 28 * + t-idx + 0xAC00 +
            ] [ f ] if*
        ] [ f ] if
    ] [ f ] if ;

CONSTANT: cjk-ideograph-ranges {
    { 0x3400 0x4DBF }
    { 0x4E00 0x9FFF }
    { 0x20000 0x2A6DF }
    { 0x2A700 0x2B73F }
    { 0x2B740 0x2B81E }
    { 0x2B820 0x2CEAD }
    { 0x2CEB0 0x2EBE0 }
    { 0x2EBF0 0x2EE5D }
    { 0x30000 0x3134A }
    { 0x31350 0x323AF }
    { 0x323B0 0x33479 }
}

CONSTANT: tangut-ideograph-ranges {
    { 0x17000 0x187FF }
    { 0x18D00 0x18D20 }
}

: in-ranges? ( ch ranges -- ? )
    [ first2 between? ] with any? ;

: hex-suffix ( ch -- str )
    >hex dup length 4 < [ 4 CHAR: 0 pad-head ] when ;

: parse-hex-suffix ( str -- ch/f )
    dup length 4 6 between? [
        dup [ "0123456789abcdef" member? ] all? [
            dup hex> dup hex-suffix rot = [ drop f ] unless
        ] [ drop f ] if
    ] [ drop f ] if ;

: algorithmic-char>name ( ch -- name/f )
    dup fixnum? [
        {
            { [ dup 0xAC00 0xD7A3 between? ] [ hangul-syllable>name ] }
            { [ dup cjk-ideograph-ranges in-ranges? ] [ hex-suffix "cjk-unified-ideograph-" prepend ] }
            { [ dup tangut-ideograph-ranges in-ranges? ] [ hex-suffix "tangut-ideograph-" prepend ] }
            { [ dup 0x18E00 0x19191 between? ] [ hex-suffix "jurchen-character-" prepend ] }
            { [ dup 0x3D000 0x3FC3F between? ] [ hex-suffix "seal-character-" prepend ] }
            [ drop f ]
        } cond
    ] [ drop f ] if ;

: algorithmic-name>char ( normalized-name -- ch/f )
    {
        { [ "hangul-syllable-" ?head ] [ name>hangul-syllable ] }
        { [ "cjk-unified-ideograph-" ?head ] [
            parse-hex-suffix dup [ dup cjk-ideograph-ranges in-ranges? [ drop f ] unless ] when
        ] }
        { [ "tangut-ideograph-" ?head ] [
            parse-hex-suffix dup [ dup tangut-ideograph-ranges in-ranges? [ drop f ] unless ] when
        ] }
        { [ "jurchen-character-" ?head ] [
            parse-hex-suffix dup [ dup 0x18E00 0x19191 between? [ drop f ] unless ] when
        ] }
        { [ "seal-character-" ?head ] [
            parse-hex-suffix dup [ dup 0x3D000 0x3FC3F between? [ drop f ] unless ] when
        ] }
        [ drop f ]
    } cond ;

: name>char* ( name -- char/f )
    normalize-unicode-name
    dup name-map at [ nip ] [ algorithmic-name>char ] if* ;

: char>name* ( char -- name/f )
    dup algorithmic-char>name [ nip ] [ name-map value-at ] if* ;

PRIVATE>

ERROR: invalid-unicode-character name ;

[
    dup name>char* [ nip ] [ invalid-unicode-character ] if*
] name>char-hook set-global
