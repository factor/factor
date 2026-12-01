! Copyright (C) 2005, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors arrays assocs calendar combinators
combinators.short-circuit concurrency.flags
concurrency.mailboxes continuations destructors documents
documents.elements fonts hashtables help help.markup help.tips
io io.directories io.files.info io.pathnames io.streams.string
io.styles kernel lexer listener literals locals math
math.vectors models models.arrow models.delay namespaces parser
prettyprint sbufs sequences source-files.errors strings system
threads ui ui.commands ui.gadgets ui.gadgets.editors
ui.gadgets.glass ui.gadgets.labeled ui.gadgets.panes
ui.gadgets.scrollers ui.gadgets.status-bar ui.gadgets.toolbar
ui.gadgets.tracks ui.gestures ui.operations ui.pens.solid
ui.theme ui.tools.browser ui.tools.common ui.tools.debugger
ui.tools.error-list ui.tools.listener.completion
ui.tools.listener.history ui.tools.listener.popups vocabs
vocabs.loader vocabs.parser vocabs.refresh words ;
IN: ui.tools.listener

TUPLE: interactor < source-editor
    output history flag mailbox thread waiting token-model word-model popup buffer eof? ;

INSTANCE: interactor input-stream

: register-self ( interactor -- )
    <mailbox> >>mailbox
    self >>thread
    f >>buffer
    f >>eof?
    drop ;

: interactor-continuation ( interactor -- continuation )
    thread>> thread-continuation ;

: interactor-busy? ( interactor -- ? )
    {
        [ waiting>> ]
        [ thread>> dup [ thread-registered? ] when ]
    } 1&& not ;

<PRIVATE

SYMBOL: +stream+

: interactor-waiting-quot? ( interactor -- ? )
    {
        [ waiting>> t eq? ]
        [ thread>> dup [ thread-registered? ] when ]
    } 1&& ;

PRIVATE>

SLOT: manifest

M: interactor manifest>>
    dup interactor-busy? [ drop f ] [
        interactor-continuation name>>
        manifest swap assoc-stack
    ] if ;

GENERIC: (word-at-caret) ( token completion-mode -- obj )

M: object (word-at-caret) 2drop f ;

M: vocab-completion (word-at-caret)
    drop dup vocab-exists? [ >vocab-link ] [ drop f ] if ;

M: word-completion (word-at-caret)
    manifest>> [
        '[ _ _ search-manifest ] [ drop f ] recover
    ] [ drop f ] if* ;

M: vocab-word-completion (word-at-caret)
    vocab-name>> lookup-word ;

: word-at-caret ( token interactor -- obj )
    completion-mode (word-at-caret) ;

: <word-model> ( interactor -- model )
    [ token-model>> 1/3 seconds <delay> ]
    [ '[ _ word-at-caret ] ] bi
    <arrow> ;

SYMBOL: interactor-style
H{ } interactor-style set-global

: interactor-font ( -- font )
    monospace-font interactor-style get {
        [ font-style of [ { bold bold-italic } member? [ t >>bold? ] when ] when* ]
        [ font-style of [ { italic bold-italic } member? [ t >>italic? ] when ] when* ]
        [ font-name of [ >>name ] when* ]
        [ font-size of [ >>size ] when* ]
        [ foreground of [ >>foreground ] when* ]
        [ background of [ >>background ] when* ]
    } cleave ;

: <interactor> ( -- gadget )
    interactor new-editor
        interactor-font >>font
        <flag> >>flag
        dup one-word-elt <element-model> >>token-model
        dup <word-model> >>word-model
        dup model>> <history-from-file> >>history ;

M: interactor graft*
    [ call-next-method ] [ dup word-model>> add-connection ] bi ;

M: interactor ungraft*
    [ dup word-model>> remove-connection ] [ call-next-method ] bi ;

M: interactor model-changed
    2dup word-model>> eq? [
        dup popup>>
        [ 2drop ] [ [ value>> ] dip show-summary ] if
    ] [ call-next-method ] if ;

M: interactor stream-element-type drop +character+ ;

GENERIC: (print-input) ( object -- )

SYMBOL: listener-input-style
H{
    { font-style bold }
} listener-input-style set-global

SYMBOL: listener-word-style
H{
    { font-name "sans-serif" }
    { font-style bold }
} listener-word-style set-global

SYMBOL: listener-output-style
H{ } listener-output-style set-global

M: input (print-input)
    dup presented associate [
        string>> listener-input-style get-global format
    ] with-nesting nl ;

M: word (print-input)
    "Command: " listener-word-style get-global format . ;

<PRIVATE

TUPLE: listener-input-command input command ;

M: listener-input-command (print-input)
    [ input>> (print-input) ] [ command>> (print-input) ] bi ;

: listener-operation-command ( target operation -- command )
    command>> over interactor? [
        [ editor-string <input> ] dip listener-input-command boa
    ] [ nip ] if ;

PRIVATE>

: print-input ( object interactor -- )
    output>> [ (print-input) ] with-output-stream* ;

: interactor-continue ( obj interactor -- )
    [ mailbox>> mailbox-put ] [ scroll>bottom ] bi ;

: interactor-finish ( interactor -- )
    [ history>> history-add ] keep
    [ print-input ]
    [ clear-editor drop ]
    [ model>> clear-undo drop ] 2tri ;

: interactor-eof ( interactor -- )
    dup interactor-busy? [
        f over interactor-continue
    ] unless drop ;

: evaluate-input ( interactor -- )
    dup interactor-busy? [ scroll>bottom ] [
        [ control-value ] keep interactor-continue
    ] if ;

<PRIVATE

: interactor-yield-as ( interactor mode -- obj )
    over thread>> self eq? [
        over waiting<<
        {
            [ flag>> raise-flag ]
            [ mailbox>> mailbox-get ]
            [ f >>waiting drop ]
        } cleave
    ] [ 2drop f ] if ;

PRIVATE>

: interactor-yield ( interactor -- obj )
    t interactor-yield-as ;

: interactor-read ( interactor -- lines )
    dup +stream+ interactor-yield-as dup [ over interactor-finish ] when nip ;

<PRIVATE

: buffer-empty? ( reader/f -- ? )
    [ [ i>> ] [ underlying>> length ] bi >= ] [ t ] if* ;

: clear-empty-buffer ( interactor -- )
    dup buffer>> buffer-empty? [ f >>buffer ] when drop ;

: lines>string ( lines -- str )
    dup [ length 1 + ] map-sum <sbuf>
    [ '[ _ [ push-all ] [ CHAR: \n swap push ] bi ] each ] keep "" like ;

: fill-buffer ( interactor -- reader/f )
    dup buffer>> dup buffer-empty? [
        drop dup eof?>> [
            f >>eof? f >>buffer drop f
        ] [
            dup interactor-read [
                dup string? [
                    over t >>eof? drop
                ] [
                    lines>string
                ] if <string-reader>
                [ >>buffer drop ] keep
            ] [
                f >>buffer drop f
            ] if*
        ] if
    ] [ nip ] if ;

:: (interactor-read-unsafe) ( n buf offset interactor -- count )
    offset n >= [ offset ] [
        interactor fill-buffer [| reader |
            n offset - buf offset tail-slice reader stream-read-unsafe
            interactor clear-empty-buffer
            offset + :> offset'
            n buf offset' interactor (interactor-read-unsafe)
        ] [ offset ] if*
    ] if ;

:: (interactor-read-until) ( seps interactor accum -- seq/f sep/f )
    interactor fill-buffer [
        seps swap stream-read-until
        interactor clear-empty-buffer
        [ [ accum push-all ] when* ] dip
        [ accum "" like swap ]
        [ seps interactor accum (interactor-read-until) ] if*
    ] [
        accum [ f ] [ "" like ] if-empty f
    ] if* ;

PRIVATE>

M: interactor stream-readln
    dup fill-buffer [
        stream-readln [ clear-empty-buffer ] dip
    ] [ drop f ] if* ;

: (call-listener) ( quot command listener -- )
    input>> dup interactor-waiting-quot? [
        [ print-input drop ]
        [ nip interactor-continue ]
        3bi
    ] [ 3drop ] if ;

M:: interactor stream-read-partial-unsafe ( n buf interactor -- count )
    n [ 0 ] [
        drop
        interactor fill-buffer [
            [ n buf ] dip stream-read-unsafe
            interactor clear-empty-buffer
        ] [ 0 ] if*
    ] if-zero ;

M: interactor stream-read-unsafe
    [ 0 ] dip (interactor-read-unsafe) ;

M: interactor stream-read1
    dup fill-buffer [
        stream-read1 [ clear-empty-buffer ] dip
    ] [ drop f ] if* ;

M:: interactor stream-read-until ( seps interactor -- seq/f sep/f )
    interactor fill-buffer [
        seps swap stream-read-until
        interactor clear-empty-buffer
        dup [ ] [
            drop [ >sbuf ] [ SBUF" " clone ] if*
            seps interactor rot (interactor-read-until)
        ] if
    ] [ f f ] if* ;

M: interactor dispose drop ;

: go-to-error ( interactor error -- )
    [ line>> 1 - ] [ column>> ] bi 2array
    over set-caret
    mark>caret ;

TUPLE: listener-gadget < tool error-summary output scroller input ;

listener-gadget default-font-size { 50 58 } n*v set-tool-dim

: listener-streams ( listener -- input output )
    [ input>> ] [ output>> <pane-stream> listener-output-style get <style-stream> ] bi ;

: init-input/output ( listener -- listener )
    <interactor>
    [ >>input ] [ pane new-pane t >>scrolls? >>output ] bi
    dup listener-streams >>output drop ;

: error-summary. ( -- )
    error-counts keys [
        H{ { table-gap { 3 3 } } } [
            [ [ [ icon>> write-image ] with-cell ] each ] with-row
        ] tabular-output
        last-element off
        { "Press " { $command tool "common" show-error-list } " to view errors." }
        print-element
    ] unless-empty ;

: <error-summary> ( -- gadget )
    error-list-model get [ drop error-summary. ] <pane-control>
    error-summary-background <solid> >>interior ;

: init-error-summary ( listener -- listener )
    <error-summary> >>error-summary
    dup error-summary>> f track-add ;

: add-listener-area ( listener -- listener )
    dup output>> margins <scroller> >>scroller
    dup scroller>> white-interior 1 track-add ;

: <listener-gadget> ( -- listener )
    vertical listener-gadget new-track with-lines
    add-toolbar
    init-input/output
    add-listener-area
    init-error-summary ;

M: listener-gadget focusable-child*
    input>> dup popup>> or ;

: wait-for-listener ( listener -- )
    input>> flag>> 5 seconds wait-for-flag-timeout ;

: listener-busy? ( listener -- ? )
    input>> interactor-waiting-quot? not ;

: listener-window* ( -- listener )
    <listener-gadget>
    dup "Listener" open-status-window ;

: listener-window ( -- )
    [ listener-window* drop ] with-ui ;

\ listener-window H{ { +nullary+ t } } define-command

: (get-listener) ( quot -- listener )
    find-window [
        [ raise-window ]
        [
            gadget-child
            [ ]
            [ input>> scroll>caret ]
            [ input>> request-focus ] tri
        ] bi
    ] [ listener-window* ] if* ; inline

: get-listener ( -- listener )
    [ listener-gadget? ] (get-listener) ;

: show-listener ( -- )
    get-listener drop ;

\ show-listener H{ { +nullary+ t } } define-command

: get-ready-listener ( -- listener )
    [
        {
            [ listener-gadget? ]
            [ listener-busy? not ]
        } 1&&
    ] (get-listener) ;

GENERIC: listener-input ( obj -- )

M: input listener-input string>> listener-input ;

M: string listener-input
    get-listener input>>
    [ set-editor-string ] [ request-focus ] bi ;

: call-listener ( quot command -- )
    get-ready-listener '[
        _ _ _ dup wait-for-listener
        [ (call-listener) ] with-ctrl-break
    ] "Listener call" spawn drop ;

M: listener-command invoke-command
    [ command-quot ] [ nip ] 2bi call-listener ;

M: listener-operation invoke-command
    [ operation-quot ] [ listener-operation-command ] 2bi call-listener ;

: eval-listener ( string -- )
    get-listener input>> [ set-editor-string ] keep
    evaluate-input ;

<PRIVATE

: (listener-run-files) ( paths -- )
    ! Resolve the whole batch before a dropped directory changes the cwd.
    [ absolute-path ] map [
        dup directory? [ set-current-directory ] [ run-file ] if
    ] each ;

PRIVATE>

: listener-run-files ( seq -- )
    [
        '[ _ (listener-run-files) ]
        \ listener-run-files
        call-listener
    ] unless-empty ;

: com-end ( listener -- )
    input>> [ history>> append-history ] [ interactor-eof ] bi ;

: clear-output ( listener -- )
    output>> clear-pane ;

\ clear-output H{ { +listener+ t } } define-command

: clear-stack ( listener -- )
    [ [ clear ] \ clear ] dip (call-listener) ;

: use-if-necessary ( word manifest -- )
    [ [ vocabulary>> ] keep ] dip pick over and [
        manifest [
            [ drop use-vocab ]
            [ name>> 1array add-words-from ] 2bi
        ] with-variable
    ] [ 3drop ] if ;

M: word accept-completion-hook
    interactor>> manifest>> use-if-necessary ;

M: object accept-completion-hook 2drop ;

: quot-action ( interactor -- lines )
    [ history>> history-add drop ] [ control-value ] [ select-all ] tri
    parse-lines-interactive ;

: do-recall? ( table error -- ? )
    [ selection>> value>> not ] [ lexer-error? ] bi* and ;

: recall-lexer-error ( interactor error -- )
    over recall-previous go-to-error ;

: make-restart-hook-quot ( error interactor -- quot )
    over '[
        dup hide-glass
        _ do-recall? [ _ _ recall-lexer-error ] when
    ] ;

: frame-debugger ( debugger -- labeled )
    "Error" debugger-color <framed-labeled-gadget> ;

:: <debugger-popup> ( error continuation interactor -- popup )
    error
    continuation
    error compute-restarts
    error interactor make-restart-hook-quot
    <debugger> frame-debugger ;

: debugger-popup ( interactor error continuation -- )
    pick <debugger-popup> one-line-elt swap show-listener-popup ;

: try-parse ( lines -- quot/f )
    [ parse-lines-interactive ] [ nip '[ _ rethrow ] ] recover ;

M: interactor stream-read-quot
    f >>eof?
    dup buffer>> buffer-empty? [
        f >>buffer
        dup interactor-yield dup array? [
            over interactor-finish try-parse
            or? [ stream-read-quot ] unless
        ] [ nip ] if
    ] [
        call-next-method
    ] if ;

: interactor-operation ( gesture interactor -- ? )
    [ token-model>> value>> ] keep word-at-caret
    [ nip ] [ gesture>operation ] 2bi
    [ invoke-command f ] [ drop t ] if* ;

M: interactor handle-gesture
    {
        { [ over key-gesture? not ] [ call-next-method ] }
        { [ dup popup>> ] [ ?check-popup { [ pass-to-popup ] [ call-next-method ] } 2&& ] }
        {
            [ dup token-model>> value>> ]
            [ { [ interactor-operation ] [ call-next-method ] } 2&& ]
        }
        [ call-next-method ]
    } cond ;

<PRIVATE

: interactor-eof-input ( interactor -- )
    dup interactor-busy? [ scroll>bottom ] [
        [ editor-string ] keep interactor-continue
    ] if ;

: at-doc-end? ( editor -- ? )
    {
        [ gadget-selection? not ]
        [ [ editor-caret ] [ model>> doc-end ] bi = ]
    } 1&& ;

PRIVATE>

: delete-next-character/eof ( interactor -- )
    {
        { [ dup model>> doc-string empty? ] [ interactor-eof ] }
        {
            [ dup { [ waiting>> +stream+ eq? ] [ at-doc-end? ] } 1&& ]
            [ interactor-eof-input ]
        }
        [ delete-next-character ]
    } cond ;

interactor "interactor" f {
    { T{ key-down f f "RET" } evaluate-input }
    { T{ key-down f f "ENTER" } evaluate-input }
    { T{ key-down f { C+ } "d" } delete-next-character/eof }
} define-command-map

interactor "completion" f {
    { T{ key-down f f "TAB" } code-completion-popup }
    { T{ key-down f { C+ } "p" } recall-previous }
    { T{ key-down f { C+ } "n" } recall-next }
    { T{ key-down f { C+ } "r" } history-completion-popup }
    { T{ key-down f { C+ } "s" } history-completion-popup }
} define-command-map

: introduction. ( -- )
    [
        default-font-size font-size associate [
            { $tip-of-the-day } print-element nl
            { $strong "Press " { $snippet "F1" } " at any time for help." } print-element nl
            vm-info print-element
        ] with-style
    ] with-default-style nl nl ;

: listener-thread ( listener -- )
    dup input>> dup output>> [
        [ com-browse ] help-hook set
        '[ [ _ input>> ] 2dip debugger-popup ] error-hook set
        error-summary? off
        introduction.
        listener
        nl
        "The listener has exited. To start it again, click 'Restart Listener'." print
    ] with-input-output+error-streams* ;

: start-listener-thread ( listener -- )
    '[
        _
        [ input>> register-self ]
        [ listener-thread ]
        bi
    ] "Listener" spawn drop ;

: restart-listener ( listener -- )
    ! Returns when listener is ready to receive input.
    {
        [ com-end ]
        [ clear-output ]
        [ input>> clear-editor ]
        [ start-listener-thread ]
        [ wait-for-listener ]
    } cleave ;

: com-help ( -- ) "help.home" com-browse ;

\ com-help H{ { +nullary+ t } } define-command

: com-auto-use ( -- )
    auto-use? toggle ;

\ com-auto-use H{ { +nullary+ t } { +listener+ t } } define-command

: com-file-drop ( -- files )
    dropped-files get-global ;

\ com-file-drop H{ { +nullary+ t } { +listener+ t } } define-command

listener-gadget "toolbar" f {
    { f restart-listener }
    { T{ key-down f ${ os macos? M+ A+ ? } "u" } com-auto-use }
    { T{ key-down f ${ os macos? M+ A+ ? } "k" } clear-output }
    { T{ key-down f ${ os macos? M+ A+ ? } "K" } clear-stack }
    { T{ key-down f f "F1" } com-help }
} define-command-map

listener-gadget "scrolling"
"The listener's scroller can be scrolled from the keyboard."
{
    { T{ key-down f ${ os macos? M+ A+ ? } "UP" } com-scroll-up }
    { T{ key-down f ${ os macos? M+ A+ ? } "DOWN" } com-scroll-down }
    { T{ key-down f ${ os macos? M+ A+ ? } "PAGE_UP" } com-page-up }
    { T{ key-down f ${ os macos? M+ A+ ? } "PAGE_DOWN" } com-page-down }
} define-command-map

listener-gadget "multi-touch" f {
    { up-action refresh-all }
} define-command-map

listener-gadget "touchbar" f {
    { f refresh-all }
    { f com-auto-use }
    { f com-help }
    { f show-error-list }
} define-command-map

listener-gadget "file-drop" "Files can be drag-and-dropped onto the listener."
{
    { T{ file-drop f f } com-file-drop }
} define-command-map

M: listener-gadget graft*
    [ call-next-method ] [ restart-listener ] bi ;

M: listener-gadget ungraft*
    [ com-end ] [ call-next-method ] bi ;

:: set-listener-font ( family size -- )
    get-listener input>> :> interactor
    interactor output>> :> output
    interactor [
        clone
        family >>name
        size >>size
    ] change-font f >>line-height drop
    family font-name output style>> set-at
    size font-size output style>> set-at ;

<PRIVATE

:: adjust-listener-font-size ( listener delta -- )
    listener delta adjust-font-size
    listener input>> :> interactor
    interactor output>> :> output
    interactor f >>line-height font>> size>>
    font-size output style>> set-at ;

: com-font-size-plus ( listener -- )
    2 adjust-listener-font-size ;

: com-font-size-minus ( listener -- )
    -2 adjust-listener-font-size ;

: com-font-size-normal ( listener -- )
    default-font-size over input>> font>> size>> - adjust-listener-font-size ;

PRIVATE>

listener-gadget "fonts" f {
    { T{ key-down f ${ os macos? M+ C+ ? } "+" } com-font-size-plus }
    { T{ key-down f ${ os macos? M+ C+ ? } "=" } com-font-size-plus }
    { T{ key-down f ${ os macos? M+ C+ ? } "_" } com-font-size-minus }
    { T{ key-down f ${ os macos? M+ C+ ? } "-" } com-font-size-minus }
    { T{ key-down f ${ os macos? M+ C+ ? } "0" } com-font-size-normal }
} define-command-map
