USING: accessors arrays assocs combinators.short-circuit fry
hints interval-maps kernel locals math math.order namespaces
sbufs sequences sorting strings unicode.breaks.private unicode.case
unicode.case.private unicode.categories unicode.collation
unicode.collation.private unicode.data unicode.data.private
unicode.normalize.private unicode.script ranges ;
IN: unicode

CATEGORY: blank Zs Zl Zp | "\r\n\t" member? ;

CATEGORY: letter Ll | "Other_Lowercase" property? ;

CATEGORY: LETTER Lu | "Other_Uppercase" property? ;

CATEGORY: Letter Lu Ll Lt Lm Lo Nl ;

CATEGORY: digit Nd Nl No ;

CATEGORY-NOT: printable Cc Cf Cs Co Cn ;

CATEGORY: alpha Lu Ll Lt Lm Lo Nd Nl No | "Other_Alphabetic" property? ;

CATEGORY: control Cc ;

CATEGORY-NOT: uncased Lu Ll Lt Lm Mn Me ;

CATEGORY-NOT: character Cn ;

CATEGORY: math Sm | "Other_Math" property? ;

: script-of ( char -- script )
    (script-of) ; inline

: name>char ( name -- char ) name>char* ; inline

: char>name ( char -- name ) char>name* ; inline

: ch>lower ( ch -- lower ) simple-lower ?at drop ; inline

: ch>upper ( ch -- upper ) simple-upper ?at drop ; inline

: ch>title ( ch -- title ) simple-title ?at drop ; inline

: first-grapheme ( entire-str start -- i )
    (first-grapheme) ;

: first-grapheme-from ( start str -- i )
    over (first-grapheme) + ;

: last-grapheme ( str -- i )
    (last-grapheme) ;

: last-grapheme-from ( end str -- i )
    swap head-slice (last-grapheme) ;

: >graphemes ( str -- graphemes )
    (>graphemes) ;

: count-graphemes ( str -- n )
    (count-graphemes) ;

: string-reverse ( str -- rts )
    >graphemes reverse! concat ;

: first-word ( str -- i )
    0 swap (first-word-from) ;

: >words ( str -- words )
    (>words) ;

: word-break-at? ( i str -- ? )
    (word-break-at?) ;

: first-word-from ( start str -- i )
    (first-word-from) ;

: last-word ( str -- i )
    dup length 1 - [
        dup 0 > [ 2dup swap word-break-at? not ] [ f ] if
    ] [ 1 - ] while nip 0 max ;

: last-word-from ( end str -- i )
    swap head-slice last-word ;

: >lower ( string -- lower )
    string>lower ;

HINTS: >lower string ;

: >upper ( string -- upper )
    string>upper ;

HINTS: >upper string ;

: capitalize ( string -- title )
    word>title ;

:: >title ( string -- title )
    locale get dup i-dot? swap lithuanian? :> ( tr? lt? )
    string length <sbuf> :> out
    string >words [ out swap tr? lt? emit-word-title ] each
    out "" like ;

HINTS: >title string ;

: >case-fold ( string -- fold )
    string>case-fold ;

HINTS: >case-fold string ;

: lower? ( string -- ? ) dup >lower sequence= ;

: upper? ( string -- ? ) dup >upper sequence= ;

: title? ( string -- ? ) dup >title sequence= ;

: case-fold? ( string -- ? ) dup >case-fold sequence= ;

: nfd ( string -- nfd )
    [ (nfd) ] with-string ;

: nfkd ( string -- nfkd )
    [ (nfkd) ] with-string ;

: string-append ( s1 s2 -- string )
    0 over ?nth non-starter? [
        [ drop length ] [ append ] 2bi
        over 0 > [ swap dupd reorder-back ] [ nip ] if
    ] [ append ] if ;

HINTS: string-append string string ;

: nfc ( string -- nfc )
    [ (nfd) combine ] with-string ;

: nfkc ( string -- nfkc )
    [ (nfkd) combine ] with-string ;

: collation-key/nfd ( string -- key nfd )
    nfd [ nfd>weights 4 weights>key ] keep ;

<PRIVATE

: level-equal? ( str1 str2 level -- ? )
    '[ nfd nfd>weights _ weights>key ] same? ; inline

PRIVATE>

: primary= ( str1 str2 -- ? )
    1 level-equal? ;

: secondary= ( str1 str2 -- ? )
    2 level-equal? ;

: tertiary= ( str1 str2 -- ? )
    3 level-equal? ;

: quaternary= ( str1 str2 -- ? )
    4 level-equal? ;

<PRIVATE

! Identical-level tie-breaker: code point order, except that U+FFFE
! gets the minimal unique weight so that "a\uFFFEb" sorts as the
! merged sort keys of "a" and "b" (UCA 18.0, Reserved Weights).
: identical-weight ( char -- weight )
    dup 0xFFFE = [ drop 0 ] [ 1 + ] if ; inline

: nfd>identical ( nfd -- identical )
    [ identical-weight ] { } map-as ;

: collation-key/identical ( string -- key identical )
    collation-key/nfd nfd>identical ;

PRIVATE>

: sort-strings ( strings -- sorted )
    [ [ collation-key/identical 2array ] keep ] map>alist
    sort-keys values ;

:: string<=> ( str1 str2 -- <=> )
    str1 collation-key/nfd :> ( k1 nfd1 )
    str2 collation-key/nfd :> ( k2 nfd2 )
    k1 k2 <=> dup +eq+ eq? [
        drop nfd1 nfd>identical nfd2 nfd>identical <=>
    ] when ;

: upper-surrogate? ( ch -- ? ) 0xD800 0xDBFF between? ; inline

: under-surrogate? ( ch -- ? ) 0xDC00 0xDFFF between? ; inline

CONSTANT: unicode-supported {
    "collation"
}

CONSTANT: unicode-unsupported {
    "bidi"
}

CONSTANT: unicode-version "18.0.0"
