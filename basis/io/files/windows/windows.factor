! Copyright (C) 2008 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien alien.c-types alien.data alien.strings
alien.syntax arrays ascii assocs classes.struct combinators
combinators.short-circuit continuations destructors environment
io io.backend io.buffers io.files io.files.private
io.files.types io.pathnames io.pathnames.private io.ports
io.streams.c io.streams.null io.timeouts kernel libc literals
locals math math.bitwise math.order namespaces sequences specialized-arrays
system threads tr vectors windows windows.errors windows.handles
windows.kernel32 windows.shell32 windows.time windows.types
windows.winsock splitting ;
SPECIALIZED-ARRAY: ushort
IN: io.files.windows

SLOT: file

: CreateFile-flags ( DWORD -- DWORD )
    flags{ FILE_FLAG_BACKUP_SEMANTICS FILE_FLAG_OVERLAPPED } bitor ;

TUPLE: win32-file < win32-handle ptr ;

: <win32-file> ( handle -- win32-file )
    win32-file new-win32-handle ;

M: win32-file dispose
    [ dup cancel-operation ] [ call-next-method ] finally ;

CONSTANT: share-mode
    flags{
        FILE_SHARE_READ
        FILE_SHARE_WRITE
        FILE_SHARE_DELETE
    }

: default-security-attributes ( -- obj )
    SECURITY_ATTRIBUTES new
    SECURITY_ATTRIBUTES heap-size >>nLength ;

TUPLE: FileArgs
    hFile lpBuffer nNumberOfBytesToRead
    lpNumberOfBytesRet lpOverlapped ;

C: <FileArgs> FileArgs

! Global variable with assoc mapping overlapped to threads
SYMBOL: pending-overlapped

TUPLE: io-callback port thread ;

C: <io-callback> io-callback

: <completion-port> ( handle existing -- handle )
    f 1 CreateIoCompletionPort dup win32-error=0/f ;

: <master-completion-port> ( -- handle )
    INVALID_HANDLE_VALUE f <completion-port> ;

SYMBOL: master-completion-port

! Nonzero completion keys are reserved for native wait notifications.
SYMBOL: completion-actions
SYMBOL: next-completion-key

: add-completion-action ( quot -- key )
    next-completion-key [ 1 + ] change-global
    next-completion-key get-global
    [ completion-actions get-global set-at ] keep ;

: remove-completion-action ( key -- )
    completion-actions get-global delete-at ;

: add-completion ( win32-handle -- win32-handle )
    dup handle>> master-completion-port get-global <completion-port> drop ;

: opened-file ( handle -- win32-file )
    check-invalid-handle <win32-file> |dispose add-completion ;

: eof? ( error -- ? )
    { [ ERROR_HANDLE_EOF = ] [ ERROR_BROKEN_PIPE = ] } 1|| ;

:: (twiddle-thumbs) ( overlapped port allow-eof? -- bytes-transferred )
    port [
        drop
        self overlapped >c-ptr pending-overlapped get-global set-at
        "I/O" suspend {
            { [ dup integer? ] [ ] }
            { [ dup array? ] [
                first dup allow-eof? [ eof? ] [ drop f ] if
                [ drop 0 ] [ throw-windows-error ] if
            ] }
            [ drop 0 ]
        } cond
    ] with-timeout ;

: twiddle-thumbs ( overlapped port -- bytes-transferred )
    t (twiddle-thumbs) ;

:: wait-for-overlapped ( nanos -- bytes-transferred overlapped error? key )
    nanos [
        dup 0 <= [ drop 0 ] [ 999999 + 1,000,000 /i 0xfffffffe min ] if
    ] [ INFINITE ] if* :> timeout
    master-completion-port get-global
    { DWORD ULONG_PTR pointer: OVERLAPPED }
    [ timeout GetQueuedCompletionStatus zero? ] with-out-parameters
    :> ( error? bytes key overlapped )
    ! The completion key is undefined when no packet was dequeued.
    bytes overlapped error? error? overlapped not and [ 0 ] [ key ] if ;

: resume-callback ( result overlapped -- )
    >c-ptr pending-overlapped get-global delete-at*
    [ resume-with ] [ 2drop ] if ;

: handle-overlapped ( nanos -- ? )
    wait-for-overlapped dup zero? [
        drop [
            [
                [ drop GetLastError 1array ] dip resume-callback t
            ] [ drop f ] if*
        ] [ resume-callback t ] if
    ] [
        ! A child can be reaped before its queued notification is consumed.
        ! Keys are never reused, so stale packets are harmless.
        [ 3drop ] dip completion-actions get-global at
        [ call( -- ) ] when* t
    ] if ;

M: win32-handle cancel-operation
    [ handle>> CancelIo win32-error=0/f ] unless-disposed ;

<PRIVATE

CONSTANT: max-iocp-drain 256

: (io-multiplex) ( nanos remaining -- )
    swap handle-overlapped [
        1 - dup 0 > [ 0 swap (io-multiplex) ] [ drop ] if
    ] [ drop ] if ;

PRIVATE>

M: windows io-multiplex
    max-iocp-drain (io-multiplex) ;

M: windows init-io
    <master-completion-port> master-completion-port set-global
    H{ } clone completion-actions set-global
    0 next-completion-key set-global
    H{ } clone pending-overlapped set-global ;

: (handle>file-size) ( handle -- n/f )
    0 ulonglong <ref> [ GetFileSizeEx ] 1check
    [ drop f ] [ drop ulonglong deref ] if-zero ;

! GetFileSizeEx errors with ERROR_INVALID_FUNCTION if handle is not seekable
: handle>file-size ( handle -- n/f )
    (handle>file-size) [
        GetLastError ERROR_INVALID_FUNCTION =
        [ win32-error ] unless f
    ] unless* ;

ERROR: seek-before-start n ;

: set-seek-ptr ( n handle -- )
    [ dup 0 < [ seek-before-start ] when ] dip ptr<< ;

M: windows tell-handle ptr>> ;

M: windows seek-handle
    swap {
        { seek-absolute [ set-seek-ptr ] }
        { seek-relative [ [ ptr>> + ] keep set-seek-ptr ] }
        { seek-end [ [ handle>> handle>file-size [ ERROR_INVALID_FUNCTION throw-windows-error ] unless* + ] keep set-seek-ptr ] }
        [ bad-seek-type ]
    } case ;

M: windows can-seek-handle?
    handle>> handle>file-size >boolean ;

M: windows handle-length
    handle>> handle>file-size
    dup { 0 f } member? [ drop f ] when ;

: (file-error?) ( n allow-eof? -- eof? )
    swap zero? [
        GetLastError {
            { [ dup expected-io-error? ] [ 2drop f ] }
            { [ over [ dup eof? ] [ f ] if ] [ 2drop t ] }
            [ nip throw-windows-error ]
        } cond
    ] [ drop f ] if ;

: file-error? ( n -- eof? )
    t (file-error?) ;

: wait-for-read ( FileArgs n port -- n )
    swap t (file-error?)
    [ 2drop 0 ] [ [ lpOverlapped>> ] dip t (twiddle-thumbs) ] if ;

: wait-for-write ( FileArgs n port -- n )
    swap f (file-error?)
    [ 2drop 0 ] [ [ lpOverlapped>> ] dip f (twiddle-thumbs) ] if ;

: wait-for-file ( FileArgs n port -- n )
    wait-for-read ;

: update-file-ptr ( n port -- )
    handle>> dup ptr>> [ rot + >>ptr drop ] [ 2drop ] if* ;

: (make-overlapped) ( -- overlapped-ext )
    OVERLAPPED malloc-struct &free ;

: make-overlapped ( handle -- overlapped-ext )
    (make-overlapped) swap
    ptr>> [ [ 32 bits >>offset ] [ -32 shift >>offset-high ] bi ] when* ;

: make-FileArgs ( port handle -- <FileArgs> )
    [ nip check-disposed handle>> ]
    [
        [ buffer>> dup buffer-length f ] dip make-overlapped
    ] 2bi <FileArgs> ;

: setup-write ( <FileArgs> -- hFile lpBuffer nNumberOfBytesToWrite lpNumberOfBytesWritten lpOverlapped )
    {
        [ hFile>> ]
        [ lpBuffer>> [ buffer@ ] [ buffer-length ] bi ]
        [ lpNumberOfBytesRet>> ]
        [ lpOverlapped>> ]
    } cleave ;

: finish-write ( n port -- )
    [ update-file-ptr ] [ buffer>> buffer-consume ] 2bi ;

M: object drain
    [
        [ make-FileArgs dup setup-write WriteFile ]
        [ drop [ wait-for-write ] [ finish-write ] bi ] 2bi f
    ] with-destructors ;

: setup-read ( <FileArgs> -- hFile lpBuffer nNumberOfBytesToRead lpNumberOfBytesRead lpOverlapped )
    {
        [ hFile>> ]
        [ lpBuffer>> [ buffer-end ] [ buffer-capacity ] bi ]
        [ lpNumberOfBytesRet>> ]
        [ lpOverlapped>> ]
    } cleave ;

: finish-read ( n port -- )
    [ update-file-ptr ] [ buffer>> buffer+ ] 2bi ;

M: object refill
    [
        [ make-FileArgs dup setup-read ReadFile ]
        [ drop [ wait-for-read ] [ finish-read ] bi ] 2bi f
    ] with-destructors ;

M: windows (wait-to-write)
    dup dup handle>> drain
    [ dupd wait-for-port (wait-to-write) ] [ drop ] if* ;

M: windows (wait-to-read)
    dup dup handle>> refill
    [ dupd wait-for-port (wait-to-read) ] [ drop ] if* ;

: make-fd-set ( socket -- fd_set )
    fd_set new [ fd_array>> 0 swap set-nth ] keep 1 >>fd_count ;

: select-sets ( socket event -- read-fds write-fds except-fds )
    [ make-fd-set ] dip +input+ = [ f f ] [ f swap f ] if ;

CONSTANT: select-timeval S{ timeval { sec 0 } { usec 1000 } }

M: windows wait-for-fd
    [ file>> handle>> 1 swap ] dip select-sets select-timeval
    select drop yield ;

: console-app? ( -- ? ) GetConsoleWindow >boolean ;

M: windows init-stdio init-c-stdio ;

: open-file ( path access-mode create-mode flags -- handle )
    [
        [ share-mode default-security-attributes ] 2dip
        CreateFile-flags f CreateFileW opened-file
    ] with-destructors ;

: open-r/w ( path -- win32-file )
    flags{ GENERIC_READ GENERIC_WRITE }
    OPEN_EXISTING 0 open-file 0 >>ptr ;

: open-read ( path -- win32-file )
    GENERIC_READ OPEN_EXISTING 0 open-file 0 >>ptr ;

: open-write ( path -- win32-file )
    GENERIC_WRITE CREATE_ALWAYS 0 open-file 0 >>ptr ;

: open-secure-write ( path -- win32-file )
    GENERIC_WRITE CREATE_NEW FILE_ATTRIBUTE_TEMPORARY open-file 0 >>ptr ;

: open-append ( path -- win32-file )
    GENERIC_WRITE OPEN_ALWAYS 0 open-file
    dup handle>> handle>file-size 0 or >>ptr ;

: maybe-create-file ( path -- win32-file ? )
    ! return true if file was just created
    [
        flags{ GENERIC_READ GENERIC_WRITE }
        share-mode default-security-attributes OPEN_ALWAYS
        0 CreateFile-flags f CreateFileW
        GetLastError ERROR_ALREADY_EXISTS = not
        [ opened-file 0 >>ptr ] dip
    ] with-destructors ;

: set-file-pointer ( win32-file length method -- )
    [ [ handle>> ] dip d>w/w LONG <ref> ] dip SetFilePointer
    INVALID_SET_FILE_POINTER = [ win32-error ] when ;

: set-end-of-file ( win32-file -- )
    handle>> SetEndOfFile win32-error=0/f ;

M: windows (file-reader)
    open-read <input-port> ;

M: windows (file-writer)
    open-write <output-port> ;

M: windows (file-writer-secure)
    open-secure-write <output-port> ;

M: windows (file-appender)
    open-append <output-port> ;

SYMBOLS: +read-only+ +hidden+ +system+
+archive+ +device+ +normal+ +temporary+
+sparse-file+ +reparse-point+ +compressed+ +offline+
+not-content-indexed+ +encrypted+ ;

SLOT: attributes

: read-only? ( file-info -- ? )
    attributes>> +read-only+ swap member? ;

: set-file-attributes ( path flags -- )
    SetFileAttributes win32-error=0/f ;

: set-file-normal-attribute ( path -- )
    FILE_ATTRIBUTE_NORMAL set-file-attributes ;

: win32-file-attributes ( n -- seq )
    {
        { +read-only+ $ FILE_ATTRIBUTE_READONLY }
        { +hidden+ $ FILE_ATTRIBUTE_HIDDEN }
        { +system+ $ FILE_ATTRIBUTE_SYSTEM }
        { +directory+ $ FILE_ATTRIBUTE_DIRECTORY }
        { +archive+ $ FILE_ATTRIBUTE_ARCHIVE }
        { +device+ $ FILE_ATTRIBUTE_DEVICE }
        { +normal+ $ FILE_ATTRIBUTE_NORMAL }
        { +temporary+ $ FILE_ATTRIBUTE_TEMPORARY }
        { +sparse-file+ $ FILE_ATTRIBUTE_SPARSE_FILE }
        { +reparse-point+ $ FILE_ATTRIBUTE_REPARSE_POINT }
        { +compressed+ $ FILE_ATTRIBUTE_COMPRESSED }
        { +offline+ $ FILE_ATTRIBUTE_OFFLINE }
        { +not-content-indexed+ $ FILE_ATTRIBUTE_NOT_CONTENT_INDEXED }
        { +encrypted+ $ FILE_ATTRIBUTE_ENCRYPTED }
    } [ mask? and* ] with { } assoc>map sift ;

: win32-file-type ( n -- symbol )
    FILE_ATTRIBUTE_DIRECTORY mask? +directory+ +regular-file+ ? ;

: (set-file-times) ( handle timestamp/f timestamp/f timestamp/f -- )
    [ timestamp>FILETIME ] tri@
    SetFileTime win32-error=0/f ;

M: windows cwd
    MAX_UNICODE_PATH dup ushort <c-array>
    [ GetCurrentDirectory win32-error=0/f ] keep alien>native-string ;

M: windows cd
    SetCurrentDirectory win32-error=0/f ;

CONSTANT: unicode-prefix "\\\\?\\"

M: windows root-directory?
    {
        { [ dup empty? ] [ drop f ] }
        { [ dup [ path-separator? ] all? ] [ drop t ] }
        { [ dup trim-tail-separators { [ length 2 = ]
          [ second CHAR: : = ] } 1&& ] [ drop t ] }
        { [ dup unicode-prefix head? ]
          [ trim-tail-separators length unicode-prefix length 2 + = ] }
        [ drop f ]
    } cond ;

: prepend-unicode-prefix ( string -- string' )
    dup unicode-prefix head? [
        unicode-prefix prepend
    ] unless ;

: remove-unicode-prefix ( string -- string' )
    unicode-prefix ?head drop ;

TR: normalize-separators "/" "\\" ;

<PRIVATE

: unc-path? ( string -- ? )
    [ "//" head? ] [ "\\\\" head? ] bi or ;

PRIVATE>

M: windows canonicalize-path
    remove-unicode-prefix canonicalize-path* ;

M: windows canonicalize-drive
    dup windows-absolute-path? [ ":" split1 [ >upper ] dip ":" glue ] when ;

M: windows canonicalize-path-full canonicalize-path canonicalize-drive >windows-path ;

M: windows root-path remove-unicode-prefix root-path* ;

M: windows relative-path remove-unicode-prefix relative-path* ;

: canonicalize-path-preserving-trailing ( path -- path' )
    dup ?last path-separator?
    [ canonicalize-path dup ?last path-separator? [ "\\" append ] unless ]
    [ canonicalize-path ] if ;

M: windows normalize-path
    dup unc-path? [
        normalize-separators
    ] [
        absolute-path
        [ canonicalize-path-preserving-trailing normalize-separators prepend-unicode-prefix ] ?call
    ] if ;

M: windows home
    {
        [ "HOME" os-env ]
        [ "HOMEDRIVE" os-env "HOMEPATH" os-env append-path ]
        [ "USERPROFILE" os-env ]
        [ my-documents ]
    } 0|| ;

: STREAM_DATA>out ( WIN32_FIND_STREAM_DATA -- pair/f )
    [ cStreamName>> alien>native-string ]
    [ StreamSize>> ] bi 2array ;

: file-streams-rest ( streams handle -- streams )
    WIN32_FIND_STREAM_DATA new
    [ FindNextStream ] 2keep
    rot zero? [
        GetLastError ERROR_HANDLE_EOF = [ win32-error ] unless
        2drop
    ] [
        pick push file-streams-rest
    ] if ;

:: file-streams ( path -- streams )
    WIN32_FIND_STREAM_DATA new :> first-stream
    path normalize-path FindStreamInfoStandard first-stream 0
    FindFirstStream check-invalid-handle :> search
    [ first-stream 1vector search file-streams-rest ]
    [ search FindClose win32-error=0/f ] finally ;

: alternate-file-streams ( path -- streams )
    file-streams [ cStreamName>> alien>native-string "::$DATA" = ] reject ;

: alternate-file-streams? ( path -- ? )
    alternate-file-streams empty? not ;
