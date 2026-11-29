! Copyright (C) 2026 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays kernel locals math sequences
sequences.private sorting vectors ;
IN: compiler.cfg.register-allocation.occupancy

! Each physical register contains disjoint inclusive ranges. Index individual
! ranges, not their convex hulls: a value can live in another value's holes.
! Entries are { start end owner assignment-order }. The order preserves the
! eviction order of the original assignment vectors, even across reinsertion.
TUPLE: register-occupancy entries serial ;

: <register-occupancy> ( -- occupancy )
    V{ } clone 0 register-occupancy boa ;

:: occupancy-lower-bound ( n entries -- i )
    0 :> lo!
    entries length :> hi!
    [ lo hi < ] [
        lo hi + 2 /i :> mid
        mid entries nth-unsafe second n <
        [ mid 1 + lo! ] [ mid hi! ] if
    ] while lo ;

:: insert-entry-in-place ( entry i entries -- )
    entries length :> len
    entry entries push
    len i - [| k |
        len k - 1 - entries nth-unsafe
        len k - entries set-nth-unsafe
    ] each-integer
    entry i entries set-nth-unsafe ;

:: occupy-ranges ( owner ranges occupancy -- )
    occupancy serial>> :> serial
    occupancy entries>> :> entries
    ranges [| range |
        range first2 owner serial 4array :> entry
        range first entries occupancy-lower-bound :> i
        i entries length =
        [ entry entries push ]
        [ entry i entries insert-entry-in-place ] if
    ] each
    occupancy serial 1 + >>serial drop ;

:: release-ranges ( owner occupancy -- )
    occupancy [ [ third owner eq? not ] filter! ] change-entries drop ;

:: occupancy-conflicts ( ranges occupancy -- owners )
    occupancy entries>> :> entries
    entries empty? [ { } ] [
        entries length :> len
        f :> hits!
        ranges [| range |
            range first entries occupancy-lower-bound :> i!
            range second :> rend
            [ i len < [ i entries nth-unsafe first rend <= ] [ f ] if ] [
                i entries nth-unsafe :> entry
                hits [
                    dup [ third entry third eq? ] any?
                    [ drop ] [ entry swap push ] if
                ] [
                    V{ } clone [ entry swap push ] keep hits!
                ] if*
                i 1 + i!
            ] while
        ] each
        hits [
            dup length 1 = [ first third 1array ] [
                [ fourth ] sort-by [ third ] map
            ] if
        ] [ { } ] if*
    ] if ;
