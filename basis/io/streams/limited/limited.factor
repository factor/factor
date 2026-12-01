! Copyright (C) 2008 Slava Pestov.
! Copyright (C) 2009 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors combinators destructors io io.encodings
io.files io.files.info io.private io.timeouts kernel locals math
math.order namespaces sbufs sequences ;
IN: io.streams.limited

TUPLE: limited-stream stream count limit current start stop ;
INSTANCE: limited-stream input-stream

: <limited-stream> ( stream limit -- stream' )
    limited-stream new
        swap >>limit
        swap >>stream
        0 >>count ;

: <limited-file-reader> ( path encoding -- stream' )
    [
        [ <file-reader> |dispose ]
        [ drop file-info size>> ] 2bi
        <limited-stream>
    ] with-destructors ;

GENERIC#: limit-stream 1 ( stream limit -- stream' )

M: decoder limit-stream
    '[ stream>> _ limit-stream ] [ code>> ] [ cr>> ] tri
    decoder boa ; inline

M: object limit-stream
    <limited-stream> ;

: limited-input ( limit -- )
    [ input-stream ] dip '[ _ limit-stream ] change ;

: with-limited-stream ( stream limit quot -- )
    [ limit-stream ] dip call ; inline

: with-limited-input ( limit quot -- )
    [ [ input-stream get ] dip limit-stream input-stream ] dip
    with-variable ; inline

ERROR: limit-exceeded n stream ;

<PRIVATE

: check-count-bounds ( n stream -- n stream )
    dup [ count>> ] [ limit>> ] bi >
    [ limit-exceeded ] when ;

: check-current-bounds ( n stream -- n stream )
    dup [ current>> ] [ start>> ] bi <
    [ limit-exceeded ] when ;

:: limited-read-budget ( n stream -- n' stream )
    n stream dup start>> [
        check-current-bounds
        [ stop>> ] [ current>> ] bi -
    ] [
        check-count-bounds
        [ limit>> ] [ count>> ] bi -
    ] if 0 max [ 0 max ] dip min stream ; inline

:: advance-limited-read ( actual stream -- )
    actual 0 > [
        stream start>> [
            stream [ actual + ] change-current drop
        ] [
            stream [ actual + ] change-count drop
        ] if
    ] when ; inline

:: maybe-read-unsafe ( n buf limited-stream quot: ( n buf stream -- count ) -- count )
    n limited-stream limited-read-budget :> ( n' lstream' )
    n' 0 <= [ 0 ] [
        n' buf lstream' stream>> quot call
        dup lstream' advance-limited-read
    ] if ; inline

PRIVATE>

M:: limited-stream stream-read1 ( stream -- elt/f )
    1 stream limited-read-budget :> ( n' lstream' )
    n' 0 <= [ f ] [
        lstream' stream>> stream-read1
        dup [ 1 lstream' advance-limited-read ] when
    ] if ;

M: limited-stream stream-read-unsafe
    [ stream-read-unsafe ] maybe-read-unsafe ;

M: limited-stream stream-read-partial-unsafe
    [ stream-read-partial-unsafe ] maybe-read-unsafe ;

<PRIVATE

: (read-until) ( stream seps buf -- stream seps buf sep/f )
    3dup [ [ stream-read1 dup ] dip member-eq? ] dip
    swap [
        drop
    ] [
        over [ push (read-until) ] [ drop ] if
    ] if ;

:: (limited-seek-target) ( n seek-type stream -- target )
    seek-type {
        { seek-absolute [ n ] }
        { seek-relative [ stream current>> n + ] }
        { seek-end [ stream stop>> n + ] }
        [ bad-seek-type ]
    } case ;

: >limited-seek ( stream -- stream' )
    dup start>> [
        dup stream-tell >>current
        dup [ current>> ] [ count>> ] bi - >>start
        dup [ start>> ] [ limit>> ] bi + >>stop
    ] unless ;

PRIVATE>

M:: limited-stream stream-read-until ( seps stream -- seq/f sep/f )
    stream seps
    stream stream-element-type +byte+ eq? [ BV{ } clone ] [ SBUF" " clone ] if
    (read-until) :> ( _ _ buf sep )
    buf empty? sep not and
    [ f f ]
    [ buf stream stream-exemplar like sep ] if ;

M: limited-stream stream-tell
    stream>> stream-tell ;

M:: limited-stream stream-seek ( n seek-type stream -- )
    stream >limited-seek drop
    n seek-type stream (limited-seek-target) :> target
    target seek-absolute stream stream>> stream-seek
    target stream current<< ;

M: limited-stream stream-seekable?
    stream>> stream-seekable? ; inline

M: limited-stream stream-length
    dup stream>> stream-length
    [ swap limit>> min ] [ drop f ] if* ; inline

M: limited-stream dispose stream>> dispose ;

M: limited-stream stream-element-type
    stream>> stream-element-type ;

M: limited-stream set-timeout
    [ stream>> ] dip set-timeout ;

GENERIC: unlimit-stream ( stream -- stream' )

M: decoder unlimit-stream
    [ stream>> unlimit-stream ] [ code>> ] [ cr>> ] tri decoder boa ;

M: limited-stream unlimit-stream stream>> ;

: unlimited-input ( -- )
    input-stream [ unlimit-stream ] change ;

: with-unlimited-stream ( stream quot -- )
    [ unlimit-stream ] dip call ; inline

: with-unlimited-input ( quot -- )
    [ input-stream get unlimit-stream input-stream ] dip
    with-variable ; inline
