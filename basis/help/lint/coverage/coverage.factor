! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays classes combinators
combinators.short-circuit command-line formatting help help.lint
help.topics io io.encodings.utf8 io.files kernel locals math
namespaces sequences sorting system vocabs vocabs.hierarchy
vocabs.hierarchy.private vocabs.loader vocabs.metadata words
words.alias ;
IN: help.lint.coverage

TUPLE: vocab-doc-report
    { vocab read-only }
    { summary? read-only }
    { about? read-only }
    { undocumented read-only }
    { unlinked read-only } ;

: word-needs-help? ( word -- ? )
    {
        [ "help" word-prop not ]
        [ predicate? not ]
        [ alias? not ]
    } 1&& ;

: undocumented-words ( vocab -- seq )
    lookup-vocab [ vocab-words [ word-needs-help? ] filter ] [ { } ] if* ;

<PRIVATE

: vocab-has-about? ( vocab -- ? )
    dup lookup-vocab [
        nip vocab-help >boolean
    ] [
        vocab-docs-path [
            dup file-exists? [ utf8 file-contents "ABOUT:" subseq-of? ] [ drop f ] if
        ] [ f ] if*
    ] if* ;

: vocab-unlinked-words ( vocab -- seq )
    lookup-vocab [
        vocab-words
        [ "help" word-prop ] filter
        [ { [ predicate? ] [ alias? ] } 1|| ] reject
        [ article-parent ] reject
    ] [ { } ] if* ;

PRIVATE>

: vocab-coverage ( vocab -- report )
    vocab-name {
        [ ]
        [ vocab-summary >boolean ]
        [ vocab-has-about? ]
        [ undocumented-words ]
        [ vocab-unlinked-words ]
    } cleave vocab-doc-report boa ;

: coverage-complete? ( report -- ? )
    {
        [ summary?>> ]
        [ about?>> ]
        [ undocumented>> empty? ]
        [ unlinked>> empty? ]
    } 1&& ;

: root-coverage ( root -- reports )
    "" vocabs-to-load [ vocab-coverage ] map ;

: prefix-coverage ( prefix -- reports )
    [ vocab-roots get ] dip '[ _ vocabs-to-load ] map concat
    [ vocab-coverage ] map ;

: print-coverage-summary ( reports -- )
    [
        length
        [ [ coverage-complete? ] count ]
        [ [ summary?>> ] reject length ]
        [ [ about?>> ] reject length ]
        [ [ undocumented>> length ] map-sum ]
        [ [ unlinked>> length ] map-sum ]
    ] cleave
    "Vocabs: %d total | %d complete | missing summary.txt: %d | missing ABOUT:: %d | undocumented words: %d | unlinked words: %d\n"
    printf ;

: print-coverage-gaps ( reports -- )
    [ coverage-complete? ] reject
    [| r |
        r vocab>>
        r summary?>> "ok" "NO-SUMMARY" ?
        r about?>> "ok" "NO-ABOUT" ?
        r undocumented>> length
        r unlinked>> length
        "  %-36s summary:%-10s about:%-8s undoc:%-4d unlinked:%d\n" printf
    ] each ;

: coverage-report ( target -- reports )
    dup vocab-roots get member?
    [ root-coverage ] [ prefix-coverage ] if ;

: check-coverage-main ( -- )
    command-line get [ "resource:core" 1array ] when-empty
    [
        dup "=== %s ===\n" printf
        coverage-report
        [ print-coverage-summary ]
        [ print-coverage-gaps ]
        [ [ coverage-complete? ] all? ] tri
    ] map [ ] all? 0 1 ? exit ;

MAIN: check-coverage-main
