USING: arrays combinators.short-circuit grouping kernel locals math
math.order sequences sequences.private ;
IN: compiler.cfg.linear-scan.ranges

! Range utilities
: intersect-range ( r1 r2 -- n/f )
    [ [ first ] bi@ > ] 2check [ swap ] when
    [ [ second ] [ first ] bi* >= ] 2check
    [ nip first ] [ 2drop f ] if ;

: split-range ( range n -- before after )
    swap first2 pick 1 + [ swap 2array ] 2bi@  ;

! Range sequence utilities
: add-new-range ( from to ranges -- )
    [ 2array ] dip push ;

: extend-last? ( to ranges -- ? )
    [ drop f ] [ last first 1 - >= ] if-empty ;

: add-range ( from to ranges -- )
    [ extend-last? ] 2check [
        [ nip last second 2array ] keep set-last
    ] [ add-new-range ] if ;

: ranges-cover? ( n ranges -- ? )
    [ first2 between? ] with any? ;

:: (intersect-ranges) ( r1 r2 i1 i2 len1 len2 -- n/f )
    i1 len1 < i2 len2 < and [
        i1 r1 nth-unsafe :> a
        i2 r2 nth-unsafe :> b
        a first :> a0
        b first :> b0
        a second :> a1
        b second :> b1
        a1 b0 < [
            r1 r2 i1 1 + i2 len1 len2 (intersect-ranges)
        ] [
            b1 a0 < [
                r1 r2 i1 i2 1 + len1 len2 (intersect-ranges)
            ] [
                a0 b0 max
            ] if
        ] if
    ] [ f ] if ;

:: intersect-ranges ( ranges1 ranges2 -- n/f )
    ranges1 length :> len1
    ranges2 length :> len2
    len1 0 = len2 0 = or [ f ] [
        ranges1 first first ranges2 last second >
        ranges2 first first ranges1 last second > or [ f ] [
            ranges1 ranges2 0 0 len1 len2 (intersect-ranges)
        ] if
    ] if ;

: shorten-ranges ( n ranges -- )
    [ empty? ]
    [ dupd add-new-range ]
    [ [ last second 2array ] keep set-last ] 1if ;

: split-last-range ( before after last n -- before' after' )
    split-range [ [ but-last ] dip suffix ] [ prefix ] bi-curry* bi* ;

: split-last-range? ( last n -- ? )
    swap second <= ;

: split-ranges ( ranges n -- before after )
    [ '[ first _ <= ] partition ]
    [
        [ over last ] dip 2dup split-last-range?
        [ split-last-range ] [ 2drop ] if
    ] bi ;

: valid-ranges? ( ranges -- ? )
    {
        [ [ first2 <= ] all? ]
        [ [ [ second ] [ first ] bi* <= ] monotonic? ]
    } 1&& ;

: fix-lower-bound ( n ranges -- ranges' )
    over '[ second _ >= ] filter unclip second swapd 2array prefix ;

: fix-upper-bound ( n ranges -- ranges' )
    over '[ first _ <= ] filter unclip-last first rot 2array suffix ;

: ranges-endpoints ( ranges -- start end )
    [ first first ] [ last last ] bi ;
