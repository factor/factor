! Copyright (C) 2008, 2009 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs combinators combinators.short-circuit hash-sets
kernel locals math math.order namespaces sbufs sequences sets
strings unicode.categories unicode.data unicode.data.private ;
QUALIFIED: ascii
IN: unicode.case

SYMBOL: locale ! Just casing locale, or overall?

<PRIVATE

: i-dot? ( locale -- ? )
    { "tr" "az" } member? ; inline

: lithuanian? ( locale -- ? ) "lt" = ; inline

! Unicode Standard Ch. 3.13 D135 (Cased) & D136 (Case_Ignorable)
CATEGORY: cased Lu Ll Lt |
    { [ "Other_Lowercase" property? ] [ "Other_Uppercase" property? ] } 1|| ;

CONSTANT: word-case-ignorables HS{
    0x0027 0x002E 0x003A 0x00B7 0x0387 0x055F 0x05F4 0x2018 0x2019
    0x2024 0x2027 0xFE13 0xFE52 0xFE55 0xFF07 0xFF0E 0xFF1A
}

CATEGORY: case-ignorable Mn Me Cf Lm Sk | word-case-ignorables in? ;

: cased-before? ( str i -- ? )
    1 - swap [ case-ignorable? not ] find-last-from nip
    [ cased? ] [ f ] if* ;

: cased-after? ( str i -- ? )
    1 + swap [ case-ignorable? not ] find-from nip
    [ cased? ] [ f ] if* ;

: final-sigma? ( str i -- ? )
    2dup cased-before? [ cased-after? not ] [ 2drop f ] if ;

:: more-above? ( str i -- ? )
    i 1 + str [
        combining-class dup 230 = [ drop t ] [ zero? ] if
    ] find-from nip [ combining-class 230 = ] [ f ] if* ;

:: before-dot? ( str i -- ? )
    i 1 + str [| ch |
        ch 0x0307 = [ t ] [ ch combining-class { 0 230 } member? ] if
    ] find-from nip [ 0x0307 = ] [ f ] if* ;

:: after-soft-dotted? ( str i -- ? )
    i 1 - str [| ch |
        ch "Soft_Dotted" property? [ t ] [ ch combining-class { 0 230 } member? ] if
    ] find-last-from nip [ "Soft_Dotted" property? ] [ f ] if* ;

:: after-i? ( str i -- ? )
    i 1 - str [| ch |
        ch CHAR: I = [ t ] [ ch combining-class { 0 230 } member? ] if
    ] find-last-from nip [ CHAR: I = ] [ f ] if* ;

: ascii-string? ( seq -- ? )
    dup string? [ aux>> not ] [ drop f ] if ; inline

: ch>lower* ( ch -- ch' ) simple-lower ?at drop ; inline
: ch>upper* ( ch -- ch' ) simple-upper ?at drop ; inline
: ch>title* ( ch -- ch' ) simple-title ?at drop ; inline

:: emit-lower-char ( out str i ch tr? lt? -- )
    ch 0x00DF < [
        {
            { [ tr? ch CHAR: I = and ] [ str i before-dot? CHAR: i 0x0131 ? out push ] }
            { [ lt? ch CHAR: I = and str i more-above? and ] [ "i\u000307" out push-all ] }
            { [ lt? ch CHAR: J = and str i more-above? and ] [ "j\u000307" out push-all ] }
            { [ lt? ch 0x00CC = and ] [ "i\u000307\u000300" out push-all ] }
            { [ lt? ch 0x00CD = and ] [ "i\u000307\u000301" out push-all ] }
            [ ch ch>lower* out push ]
        } cond
    ] [
        {
            { [ ch 0x03A3 = ] [ str i final-sigma? 0x03C2 0x03C3 ? out push ] }
            { [ tr? ch 0x0130 = and ] [ CHAR: i out push ] }
            { [ tr? ch 0x0307 = and str i after-i? and ] [ ] }
            { [ lt? ch 0x0128 = and ] [ "i\u000307\u000303" out push-all ] }
            { [ lt? ch 0x012E = and str i more-above? and ] [ "\u00012f\u000307" out push-all ] }
            [
                ch special-case
                [ lower>> out push-all ]
                [ ch ch>lower* out push ] if*
            ]
        } cond
    ] if ; inline

:: emit-upper-char ( out str i ch tr? lt? -- )
    {
        { [ tr? ch CHAR: i = and ] [ 0x0130 out push ] }
        { [ lt? ch 0x0307 = and str i after-soft-dotted? and ] [ ] }
        { [ ch 0x00DF < ] [ ch ch>upper* out push ] }
        [
            ch special-case
            [ upper>> out push-all ]
            [ ch ch>upper* out push ] if*
        ]
    } cond ; inline

:: emit-title-char ( out str i ch tr? lt? -- )
    {
        { [ tr? ch CHAR: i = and ] [ 0x0130 out push ] }
        { [ ch 0x00DF < ] [ ch ch>title* out push ] }
        [
            ch special-case
            [ title>> out push-all ]
            [ ch ch>title* out push ] if*
        ]
    } cond ; inline

:: string>lower ( str -- lower )
    locale get dup i-dot? swap lithuanian? :> ( tr? lt? )
    tr? not str ascii-string? and [
        str ascii:>lower
    ] [
        str length <sbuf> :> out
        str [| ch i | out str i ch tr? lt? emit-lower-char ] each-index
        out "" like
    ] if ; inline

:: string>upper ( str -- upper )
    locale get dup i-dot? swap lithuanian? :> ( tr? lt? )
    tr? not str ascii-string? and [
        str ascii:>upper
    ] [
        str length <sbuf> :> out
        str [| ch i | out str i ch tr? lt? emit-upper-char ] each-index
        out "" like
    ] if ; inline

:: emit-word-title ( out word tr? lt? -- )
    word [ cased? ] find drop :> first-cased
    first-cased [
        word [| ch i |
            {
                { [ i first-cased < ] [ ch out push ] }
                { [ i first-cased = ] [ out word i ch tr? lt? emit-title-char ] }
                { [ lt? ch 0x0307 = and word i after-soft-dotted? and ] [ ] }
                [ out word i ch tr? lt? emit-lower-char ]
            } cond
        ] each-index
    ] [
        word out push-all
    ] if ; inline

:: word>title ( word -- title )
    locale get dup i-dot? swap lithuanian? :> ( tr? lt? )
    word length <sbuf> :> out
    out word tr? lt? emit-word-title
    out "" like ; inline

:: emit-case-fold-char ( out ch -- )
    {
        { [ ch 0x0080 < ] [ ch ascii:ch>lower out push ] }
        { [ ch 0x0131 = ] [ ch out push ] }
        { [ ch 0x1E9E = ] [ "ss" out push-all ] }
        { [ ch 0x13A0 0x13F5 between? ] [ ch out push ] }
        { [ ch 0x13F8 0x13FD between? ch 0xAB70 0xABBF between? or ] [ ch ch>upper* out push ] }
        { [ ch 0x0130 = ] [ "i\u000307" out push-all ] }
        [
            ch special-case [
                upper>> [ ch>lower* out push ] each
            ] [
                ch ch>upper* ch>lower* out push
            ] if*
        ]
    } cond ; inline

:: string>case-fold ( str -- fold )
    str ascii-string? [
        str ascii:>lower
    ] [
        str length <sbuf> :> out
        str [ out swap emit-case-fold-char ] each
        out "" like
    ] if ; inline

PRIVATE>
