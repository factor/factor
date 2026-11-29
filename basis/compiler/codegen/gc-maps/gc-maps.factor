! Copyright (C) 2011 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs bit-arrays
compiler.codegen.relocation cpu.architecture kernel layouts
locals make math math.order namespaces sequences ;
IN: compiler.codegen.gc-maps

SYMBOLS: return-addresses gc-maps ;

: gc-map-needed? ( gc-map/f -- ? )
    dup [
        [ gc-roots>> empty? ] [ derived-roots>> empty? ] bi and not
    ] when ;

: gc-map-here ( gc-map -- )
    dup gc-map-needed? [
        gc-maps get push
        compiled-offset return-addresses get push
    ] [ drop ] if ;

: integers>bits ( seq n -- bit-array )
    <bit-array> [ '[ [ t ] dip _ set-nth ] each ] keep ;

: largest-spill-slot ( seqs -- n )
    -1 [ [ max ] each ] reduce 1 + ;

:: emit-gc-roots ( seqs -- n )
    ! seqs is a sequence of sequences of integers 0..n-1
    seqs largest-spill-slot :> n
    n 0 > [
        seqs length n * <bit-array> :> bits
        seqs [| seq i |
            i n * :> base
            seq [ base + t swap bits set-nth ] each
        ] each-index
        bits underlying>> %
    ] when n ;

: emit-uint ( n -- )
    building get push-uint ;

: emit-uints ( n -- )
    [ emit-uint ] each ;

: gc-root-offsets ( gc-map -- offsets )
    gc-roots>> [ gc-root-offset ] map ;

: emit-gc-info-bitmap ( gc-maps -- spill-count )
    [ gc-root-offsets ] map emit-gc-roots ;

: emit-base-table ( alist longest -- )
    -1 <array> <enumerated> swap assoc-union! seq>> emit-uints ;

: derived-root-offsets ( gc-map -- offsets )
    derived-roots>> [ [ gc-root-offset ] bi@ ] assoc-map ;

: emit-base-tables ( gc-maps -- count )
    dup [ derived-roots>> empty? ] all? [ drop 0 ] [
        [ derived-root-offsets ] map
        dup [ keys ] map largest-spill-slot
        [ '[ _ emit-base-table ] each ] keep
    ] if ;

: serialize-gc-maps ( -- byte-array )
    return-addresses get empty? [ B{ 0 0 0 0 } ] [
        [
            gc-maps get [ emit-gc-info-bitmap ] [ emit-base-tables ] bi 2array
            return-addresses get emit-uints
            emit-uints
            return-addresses get length emit-uint
        ] B{ } make
    ] if ;

: emit-gc-maps ( -- )
    serialize-gc-maps [
        length compiled-offset +
        [ data-alignment get align ] keep -
        (align-code)
    ] [ % ] bi ;
