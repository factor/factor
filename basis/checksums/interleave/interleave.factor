! Copyright (C) 2009 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors checksums kernel locals math math.order
sequences vectors ;
IN: checksums.interleave

<PRIVATE

: seq-exemplar ( seq -- exemplar )
    dup slice? [ seq>> ] when ; inline

PRIVATE>

:: seq>2seq ( seq -- seq1 seq2 )
    ! { abcdefgh } -> { aceg } { bdfh }
    seq length :> len
    len 1 + 2/ <vector> :> evens
    len 2/ <vector> :> odds
    len <iota> [| i |
        i seq nth i even? evens odds ? push
    ] each
    seq seq-exemplar :> ex
    evens ex like odds ex like ;

:: 2seq>seq ( seq1 seq2 -- seq )
    ! { aceg } { bdfh } -> { abcdefgh }
    seq1 length seq2 length min :> n
    seq1 length seq2 length + <vector> :> out
    n <iota> [| i |
        i seq1 nth out push
        i seq2 nth out push
    ] each
    seq1 length n > [ seq1 n tail-slice out push-all ] when
    seq2 length n > [ seq2 n tail-slice out push-all ] when
    out seq1 seq-exemplar like ;

:: interleaved-checksum ( bytes checksum -- seq )
    bytes [ zero? ] trim-head
    dup length odd? [ rest-slice ] when
    seq>2seq [ checksum checksum-bytes ] bi@ 2seq>seq ;
