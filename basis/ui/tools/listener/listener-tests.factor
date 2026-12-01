USING: accessors arrays calendar combinators.short-circuit
concurrency.promises continuations documents io io.directories
io.encodings.utf8 io.files io.pathnames io.streams.string kernel lexer
listener locals math namespaces parser quotations sequences threads
tools.test tools.time ui.gadgets.debug ui.gadgets.editors
ui.gadgets.panes ui.gestures ui.operations ui.tools.common
ui.tools.listener ui.tools.listener.private vocabs.parser ;
IN: ui.tools.listener.tests

! Quotation commands retain the source input as well as the command name (#363).
{ "2 2 +\nCommand: time\n" } [
    <interactor> "2 2 +" over set-editor-string
    [ ] \ time <operation> listener-operation-command
    [ (print-input) ] with-string-writer
] unit-test

! Operations on other objects do not echo unrelated listener editor contents.
{ "Command: time\n" } [
    [ 2 2 + ] [ ] \ time <operation> listener-operation-command
    [ (print-input) ] with-string-writer
] unit-test

! Both Enter keys retain Shift's editor newline behavior.
{ "\n" "\n" } [
    { "RET" "ENTER" } [
        [ { S+ } swap key-down boa ] [ drop <interactor> ] bi
        [ handle-gesture drop ] keep editor-string
    ] map first2
] unit-test

! Finder folder drops change the listener's directory instead of running it.
{ t } [
    [
        "project with spaces" make-directory
        "project with spaces" absolute-path
        dup 1array (listener-run-files) current-directory get =
    ] with-test-directory
] unit-test

! File paths in the same batch remain relative to the original directory.
{ "ran" } [
    [
        "project" make-directory
        "USING: io.files io.encodings.utf8 ; \"ran\" \"result\" utf8 set-file-contents"
        "script.factor" utf8 set-file-contents
        { "project" "script.factor" } (listener-run-files)
        "result" utf8 file-contents
    ] with-test-directory
] unit-test

{ t } [
    [
        "first" make-directory "second" make-directory
        "second" absolute-path
        { "first" "second" } (listener-run-files)
        current-directory get =
    ] with-test-directory
] unit-test

{ t } [
    current-directory get { } listener-run-files current-directory get =
] unit-test

[
    [ { "missing.factor" } (listener-run-files) ] with-test-directory
] must-fail

[
    [ ] [ <interactor> <pane> <pane-stream> >>output "interactor" set ] unit-test

    [ ] [ "interactor" get register-self ] unit-test

    [ ] [ "[ 1 2 3" "interactor" get set-editor-string ] unit-test

    [ ] [ <promise> "promise" set ] unit-test

    [
        self "interactor" get thread<<
        "interactor" get stream-read-quot "promise" get fulfill
    ] "Interactor test" spawn drop

    ! This should not throw an exception
    [ ] [ T{ key-down f f "ENTER" } "interactor" get handle-gesture drop ] unit-test

    [ ] [ [ "interactor" get interactor-busy? ] [ yield ] while ] unit-test

    [ ] [ "[ 1 2 3 ]" "interactor" get set-editor-string ] unit-test

    [ ] [ T{ key-down f f "ENTER" } "interactor" get handle-gesture drop ] unit-test

    [ [ [ 1 2 3 ] ] ] [ "promise" get 5 seconds ?promise-timeout ] unit-test
] with-interactive-vocabs

[
    [ ] [ <interactor> <pane> <pane-stream> >>output "interactor" set ] unit-test

    [ ] [ "interactor" get register-self ] unit-test

    { } [ <promise> "promise" set ] unit-test

    [
        self "interactor" get thread<<
        "interactor" get stream-readln "promise" get fulfill
    ] "Interactor test" spawn drop

    [ ] [ "hi" "interactor" get set-editor-string ] unit-test

    [ ] [ [ "interactor" get interactor-busy? ] [ yield ] while ] unit-test

    [ ] [ "interactor" get evaluate-input ] unit-test

    [ "hi" ] [ "promise" get 5 seconds ?promise-timeout ] unit-test

    [ ] [ <promise> "promise" set ] unit-test

    [
        "interactor" get register-self
        "\n" "interactor" get stream-read-until 2array "promise" get fulfill
    ] "Interactor test" spawn drop

    [ ] [ "Hello\nWorld\n" "interactor" get set-editor-string ] unit-test

    [ ] [ [ "interactor" get interactor-busy? ] [ yield ] while ] unit-test

    [ ] [ "interactor" get evaluate-input ] unit-test

    [ { "Hello" 10 } ] [ "promise" get 5 seconds ?promise-timeout ] unit-test

    [ ] [ <promise> "promise" set ] unit-test

    [
        "interactor" get register-self
        "C\n" "interactor" get stream-read-until 2array "promise" get fulfill
    ] "Interactor test" spawn drop

    [ ] [ "ABCDEFGHIJKLM" "interactor" get set-editor-string ] unit-test

    [ ] [ [ "interactor" get interactor-busy? ] [ yield ] while ] unit-test

    [ ] [ "interactor" get evaluate-input ] unit-test

    [ { "AB" 67 } ] [ "promise" get 5 seconds ?promise-timeout ] unit-test

    [ ] [ <promise> "promise" set ] unit-test

    [
        "interactor" get register-self
        "Z" "interactor" get stream-read-until 2array "promise" get fulfill
    ] "Interactor test" spawn drop

    [ ] [ "Hello\nWorld" "interactor" get set-editor-string ] unit-test

    [ ] [ [ "interactor" get interactor-busy? ] [ yield ] while ] unit-test

    [ ] [ "interactor" get evaluate-input ] unit-test

    [ ] [ "interactor" get interactor-eof ] unit-test

    { { "Hello\nWorld\n" f } } [
        "promise" get 5 seconds ?promise-timeout
    ] unit-test
] with-interactive-vocabs

! Hang
[ <interactor> <pane> <pane-stream> >>output "interactor" set ] must-not-fail

[ [ "interactor" get stream-read-quot drop ] "A" spawn ] must-not-fail

[ [ "interactor" get stream-read-quot drop ] "B" spawn ] must-not-fail

{ } [ 1 seconds sleep ] unit-test

{ } [ "interactor" get interactor-eof ] unit-test

{ } [ <interactor> <pane> <pane-stream> >>output "interactor" set ] unit-test

CONSTANT: text "Hello world.\nThis is a test."

{ } [ text "interactor" get set-editor-string ] unit-test

{ } [ <promise> "promise" set ] unit-test

{ } [
    [
        "interactor" get register-self
        "interactor" get stream-contents "promise" get fulfill
    ] in-thread
] unit-test

{ } [ 100 milliseconds sleep ] unit-test

{ } [ "interactor" get evaluate-input ] unit-test

{ } [ 100 milliseconds sleep ] unit-test

{ } [ "interactor" get interactor-eof ] unit-test

{ t } [ "promise" get 2 seconds ?promise-timeout text "\n" append = ] unit-test

{ } [ <interactor> <pane> <pane-stream> >>output "interactor" set ] unit-test

{ } [ text "interactor" get set-editor-string ] unit-test

{ } [ <promise> "promise" set ] unit-test

{ } [
    [
        "interactor" get register-self
        "interactor" get stream-read1 "promise" get fulfill
    ] in-thread
] unit-test

{ } [ 100 milliseconds sleep ] unit-test

{ } [ "interactor" get evaluate-input ] unit-test

{ CHAR: H } [ "promise" get 2 seconds ?promise-timeout ] unit-test

{ } [ <listener-gadget> [ ] with-grafted-gadget ] unit-test

{ } [ <listener-gadget> "listener" set ] unit-test

"listener" get [
    <interactor> <pane> <pane-stream> >>output "i" set

    [ t ] [ "i" get interactor? ] unit-test

    [ ] [ "SYMBOL:" "i" get set-editor-string ] unit-test

    [ ] [
        "i" get [ { "SYMBOL:" } parse-lines ] [ go-to-error ] recover
    ] unit-test

    [ t ] [
        "i" get model>> doc-end
        "i" get editor-caret =
    ] unit-test

    ! Race condition discovered by SimonRC
    [ ] [
        [
            "listener" get input>>
            [ stream-read-quot drop ]
            [ stream-read-quot drop ] bi
        ] "OH, HAI" spawn drop
    ] unit-test

    [ ] [ "listener" get clear-output ] unit-test

    [ ] [ "listener" get restart-listener ] unit-test

    [ ] [ 1 seconds sleep ] unit-test

    [ ] [ "listener" get com-end ] unit-test
] with-grafted-gadget

{ } [ \ + <interactor> manifest>> use-if-necessary ] unit-test

{ } [ <listener-gadget> "l" set ] unit-test
{ } [ "l" get com-scroll-up ] unit-test
{ } [ "l" get com-scroll-down ] unit-test

! stream-read-quot
{ [ 3 4 + ] } [
    <listener-gadget> input>> [ register-self ] keep
    [ { "3 4 +" } swap interactor-continue ] keep
    [ "math" use-vocab stream-read-quot ] with-manifest
] unit-test

! try-parse
{ [ sq ] t t } [
    [
        "math" use-vocab
        { "sq" } try-parse
        { "[" } try-parse first lexer-error?
        { "goga" } try-parse
        { [ quotation-like? ] [ length 2 = ] [ first lexer-error? ] } 1&&
    ] with-manifest
] unit-test

! Issue #1281: multi-line / multi-read buffering in interactor streams
: wait-interactor ( interactor -- )
    [ dup interactor-busy? ] [ yield ] while drop ;

: send-input ( str interactor -- )
    dup wait-interactor
    tuck set-editor-string
    [ evaluate-input ]
    [ [ dup editor-string empty? ] [ yield ] until drop ] bi ;

: send-eof-input ( str interactor -- )
    dup wait-interactor
    tuck set-editor-string
    [ end-of-document ]
    [ delete-next-character/eof ] bi ;

:: run-interactor-test ( reader-quot: ( interactor -- result ) driver-quot: ( interactor -- ) -- result )
    <interactor> <pane> <pane-stream> >>output :> i
    <promise> :> p
    [
        i register-self
        i reader-quot call p fulfill
    ] "Interactor #1281 test" spawn drop
    i driver-quot call
    p 5 seconds ?promise-timeout ; inline

[
    ! readln readln on pasted two lines
    { "Line1" "Line2" } [
        [ [ stream-readln ] [ stream-readln ] bi 2array ]
        [ "Line1\nLine2" swap send-input ]
        run-interactor-test first2
    ] unit-test

    ! read1 read1 read1 on a single line
    { CHAR: a CHAR: b CHAR: \n } [
        [ [ stream-read1 ] [ stream-read1 ] [ stream-read1 ] tri 3array ]
        [ "ab" swap send-input ]
        run-interactor-test first3
    ] unit-test

    ! Multiple stream-read calls on one line + spanning two submissions
    { "Hello" " World" } [
        [ [ 5 swap stream-read ] [ 6 swap stream-read ] bi 2array ]
        [ "Hello World" swap send-input ]
        run-interactor-test first2
    ] unit-test

    { "Hello\nWorld!" } [
        [ 12 swap stream-read ]
        [ [ "Hello" swap send-input ] [ "World!" swap send-input ] bi ]
        run-interactor-test
    ] unit-test

    ! Sequential stream-read-until calls preserve unconsumed input
    { "AB" CHAR: C "DEFGHIJKLM" CHAR: \n } [
        [ [ "C\n" swap stream-read-until ] [ "\n" swap stream-read-until ] bi 4array ]
        [ "ABCDEFGHIJKLM" swap send-input ]
        run-interactor-test first4
    ] unit-test

    ! stream-read-until spanning multiple submissions
    { "hello\nworld" CHAR: x } [
        [ "x" swap stream-read-until 2array ]
        [ [ "hello" swap send-input ] [ "worldx" swap send-input ] bi ]
        run-interactor-test first2
    ] unit-test

    ! Immediate EOF on stream-read-until returns f f
    { f f } [
        [ "\n" swap stream-read-until 2array ]
        [ dup wait-interactor interactor-eof ]
        run-interactor-test first2
    ] unit-test

    ! readln followed by stream-read-quot on pasted input
    { "header" [ 1 2 + ] } [
        [
            [
                "math" use-vocab
                [ stream-readln ] [ stream-read-quot ] bi 2array
            ] with-manifest
        ]
        [ "header\n1 2 +" swap send-input ]
        run-interactor-test first2
    ] unit-test

    ! Ctrl-D at end of non-empty input during stream-read-until returns input + f
    ! without exiting a subsequent stream-read-quot
    { "asdf" f [ 1 2 + ] } [
        [
            [
                "math" use-vocab
                [ "\n" swap stream-read-until ] [ stream-read-quot ] bi 3array
            ] with-manifest
        ]
        [
            [ "asdf" swap send-eof-input ]
            [ [ dup interactor-waiting-quot? ] [ yield ] until drop ]
            [ "1 2 +" swap send-input ] tri
        ]
        run-interactor-test first3
    ] unit-test

    ! Ctrl-D in middle of input during stream read deletes next char instead of EOF
    { "adf" f } [
        [ "\n" swap stream-read-until 2array ]
        [
            dup wait-interactor
            "asdf" over set-editor-string
            { 0 1 } over set-caret dup mark>caret
            dup delete-next-character/eof
            dup end-of-document
            delete-next-character/eof
        ]
        run-interactor-test first2
    ] unit-test

    ! read-contents and read-lines with trailing Ctrl-D line (no extra newline)
    { "line1\nasdf" } [
        [ stream-contents ]
        [ [ "line1" swap send-input ] [ "asdf" swap send-eof-input ] bi ]
        run-interactor-test
    ] unit-test

    { { "a" "b" } } [
        [ stream-lines ]
        [ [ "a" swap send-input ] [ "b" swap send-eof-input ] bi ]
        run-interactor-test
    ] unit-test

    ! stream-read with fewer chars than requested + Ctrl-D returns short read
    { "asdf" } [
        [ 10 swap stream-read ]
        [ "asdf" swap send-eof-input ]
        run-interactor-test
    ] unit-test

    ! Waiting in stream read is busy for quot commands; Ctrl-D at quot prompt
    ! on non-empty input is a no-op
    { t f [ 42 ] } [
        [| |
            <interactor> <pane> <pane-stream> >>output :> i
            <promise> :> p
            [
                i register-self
                [
                    i stream-readln drop
                    i stream-read-quot p fulfill
                ] with-manifest
            ] "Interactor #1281 waiting modes" spawn drop
            i wait-interactor
            i interactor-waiting-quot? not
            "x" i send-input
            [ i interactor-waiting-quot? ] [ yield ] until
            i interactor-waiting-quot? not
            "42" i set-editor-string
            i end-of-document
            i delete-next-character/eof
            i evaluate-input
            p 5 seconds ?promise-timeout
        ] call
    ] unit-test
] with-interactive-vocabs
