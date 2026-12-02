! Copyright (C) 2006 Chris Double, 2008 Peter Burns, 2009 Philipp Winkler

USING: accessors assocs combinators formatting io
io.encodings.utf16.private io.encodings.utf8 io.files
io.streams.string kernel kernel.private linked-assocs locals
make math math.order math.parser mirrors namespaces sbufs
sequences sequences.private strings summary tr vectors
vocabs.loader words ;

IN: json

SINGLETON: json-null

ERROR: json-error ;

ERROR: json-fp-special-error value ;

M: json-fp-special-error summary
    value>> "JSON serialization: illegal float: %u" sprintf ;

: if-json-null ( x if-null else -- )
    [ dup json-null? ]
    [ [ drop ] prepose ]
    [ ] tri* if ; inline

: json-null>f ( obj/json-null -- obj/f )
    dup json-null = [ drop f ] when ; inline

: when-json-null ( x if-null -- ) [ ] if-json-null ; inline

: unless-json-null ( x else -- ) [ ] swap if-json-null ; inline

SYMBOL: json-allow-non-string-keys?
t json-allow-non-string-keys? set-global

<PRIVATE

ERROR: not-a-json-number string ;

CONSTANT: json-max-depth 1000

: json-ws? ( ch -- ? )
    { fixnum } declare
    dup 32 <= [
        {
            { CHAR: \s [ t ] }
            { CHAR: \t [ t ] }
            { CHAR: \n [ t ] }
            { CHAR: \r [ t ] }
            [ drop f ]
        } case
    ] [ drop f ] if ; inline

: json-delim? ( ch -- ? )
    { fixnum } declare
    {
        { CHAR: \s [ t ] }
        { CHAR: \t [ t ] }
        { CHAR: \n [ t ] }
        { CHAR: \r [ t ] }
        { CHAR: ,  [ t ] }
        { CHAR: :  [ t ] }
        { CHAR: }  [ t ] }
        { CHAR: ]  [ t ] }
        [ drop f ]
    } case ; inline

: json-digit? ( ch -- ? )
    { fixnum } declare CHAR: 0 CHAR: 9 between? ; inline

: json-hex-digit ( ch -- n )
    { fixnum } declare
    {
        { [ dup CHAR: 0 CHAR: 9 between? ] [ CHAR: 0 - ] }
        { [ dup CHAR: a CHAR: f between? ] [ CHAR: a - 10 + ] }
        { [ dup CHAR: A CHAR: F between? ] [ CHAR: A - 10 + ] }
        [ drop json-error ]
    } cond ; inline

: first-surrogate? ( hex -- ? ) 0xd800 0xdbff between? ; inline

: second-surrogate? ( hex -- ? ) 0xdc00 0xdfff between? ; inline

: surrogate? ( ch -- ? ) 0xd800 0xdfff between? ; inline

: decode-utf16-surrogate-pair ( hex1 hex2 -- char )
    [ 0x3ff bitand ] bi@ [ 10 shift ] dip bitor 0x10000 + ; inline

: skip-digits ( i len str -- i' )
    { fixnum fixnum string } declare
    2over < [
        pick over nth-unsafe json-digit? [
            [ 1 + ] 2dip skip-digits
        ] [ 2drop ] if
    ] [ 2drop ] if ;

:: valid-json-number? ( str -- ? )
    str length :> len
    len 0 = [ f ] [
        0 :> i!
        i str nth-unsafe dup CHAR: - = swap CHAR: + = or [
            i 1 + i!
        ] when
        i len >= [ f ] [
            i str nth-unsafe {
                { [ dup CHAR: 0 = ] [
                    drop i 1 + i!
                    i len < [ i str nth-unsafe json-digit? not ] [ t ] if
                ] }
                { [ dup json-digit? ] [
                    drop i 1 + len str skip-digits i! t
                ] }
                [ drop f ]
            } cond [
                i len < [
                    i str nth-unsafe CHAR: . = [
                        i 1 + i!
                        i len < [
                            i str nth-unsafe json-digit? [
                                i 1 + len str skip-digits i! t
                            ] [ f ] if
                        ] [ f ] if
                    ] [ t ] if
                ] [ t ] if [
                    i len < [
                        i str nth-unsafe dup CHAR: e = swap CHAR: E = or [
                            i 1 + i!
                            i len < [
                                i str nth-unsafe dup CHAR: + = swap CHAR: - = or [
                                    i 1 + i!
                                ] when
                            ] when
                            i len < [
                                i str nth-unsafe json-digit? [
                                    i 1 + len str skip-digits i! t
                                ] [ f ] if
                            ] [ f ] if
                        ] [ t ] if
                    ] [ t ] if [
                        i len =
                    ] [ f ] if
                ] [ f ] if
            ] [ f ] if
        ] if
    ] if ;

: parse-json-number ( str -- num )
    {
        { "Infinity" [ 1/0. ] }
        { "-Infinity" [ -1/0. ] }
        { "NaN" [ 0/0. ] }
        { "-0" [ -0.0 ] }
        [
            dup valid-json-number?
            [ [ string>number ] [ not-a-json-number ] ?unless ]
            [ not-a-json-number ] if
        ]
    } case ;

! Stream JSON parser

: json-expect ( token stream -- )
    [ dup length ] [ stream-read ] bi* = [ json-error ] unless ; inline

: stream-skip-ws ( stream ch -- stream ch' )
    [ dup stream-read1 ] unless*
    dup [
        dup json-ws? [ drop f stream-skip-ws ] when
    ] when ;

: stream-read-hex-digit ( stream -- n )
    stream-read1 [ json-error ] unless* json-hex-digit ; inline

:: stream-read-4hex ( stream -- hex )
    stream stream-read-hex-digit 12 shift
    stream stream-read-hex-digit 8 shift bitor
    stream stream-read-hex-digit 4 shift bitor
    stream stream-read-hex-digit bitor ;

:: stream-read-unicode-escape ( stream -- char )
    stream stream-read-4hex :> hex1
    hex1 first-surrogate? [
        "\\u" stream json-expect
        stream stream-read-4hex :> hex2
        hex2 second-surrogate? [ json-error ] unless
        hex1 hex2 decode-utf16-surrogate-pair
    ] [
        hex1 second-surrogate? [ json-error ] when
        hex1
    ] if ;

: check-no-control-chars ( str -- str )
    dup [ 32 < ] any? [ json-error ] when ; inline

DEFER: (stream-read-string)

: (stream-read-escape) ( stream accum -- accum )
    { sbuf } declare
    over stream-read1 {
        { CHAR: \" [ CHAR: \" ] }
        { CHAR: \\ [ CHAR: \\ ] }
        { CHAR: /  [ CHAR: / ] }
        { CHAR: b  [ CHAR: \b ] }
        { CHAR: f  [ CHAR: \f ] }
        { CHAR: n  [ CHAR: \n ] }
        { CHAR: r  [ CHAR: \r ] }
        { CHAR: t  [ CHAR: \t ] }
        { CHAR: u  [ over stream-read-unicode-escape ] }
        [ drop f ]
    } case [ suffix! (stream-read-string) ] [ json-error ] if* ;

: (stream-read-string) ( stream accum -- accum )
    { sbuf } declare
    "\\\"" pick stream-read-until [ check-no-control-chars append! ] dip {
        { CHAR: \" [ nip ] }
        { CHAR: \\ [ (stream-read-escape) ] }
        [ drop json-error ]
    } case ;

: stream-read-string ( stream -- str )
    "\\\"" over stream-read-until [ check-no-control-chars ] dip {
        { CHAR: \" [ nip ] }
        { CHAR: \\ [ >sbuf (stream-read-escape) "" like ] }
        [ drop json-error ]
    } case ;

:: stream-read-number ( stream ch -- stream ch' num )
    "\s\t\r\n,:}]" stream stream-read-until :> ( rest next-ch )
    ch 1string rest append parse-json-number :> num
    stream next-ch num ;

DEFER: stream-read-value

:: stream-read-array-elements ( stream ch depth accum -- stream ch' array )
    stream ch depth stream-read-value :> ( _ ch1 val )
    val accum push
    stream ch1 stream-skip-ws :> ( _ ch2 )
    ch2 {
        { CHAR: , [ stream f depth accum stream-read-array-elements ] }
        { CHAR: ] [ stream f accum { } like ] }
        [ drop json-error ]
    } case ;

:: stream-read-array ( stream depth -- stream ch' array )
    depth 0 <= [ json-error ] when
    stream f stream-skip-ws :> ( _ ch1 )
    ch1 [ json-error ] unless
    ch1 CHAR: ] = [
        stream f { } clone
    ] [
        stream ch1 depth 1 - V{ } clone stream-read-array-elements
    ] if ;

:: stream-read-object-pairs ( stream ch depth accum -- stream ch' obj )
    stream ch stream-skip-ws :> ( _ ch1 )
    ch1 [ json-error ] unless
    ch1 CHAR: \" = [
        stream f stream stream-read-string
    ] [
        json-allow-non-string-keys? get [ json-error ] unless
        stream ch1 depth stream-read-value
    ] if :> ( _ ch2 key )
    stream ch2 stream-skip-ws :> ( _ ch3 )
    ch3 CHAR: : = [ json-error ] unless
    stream f depth stream-read-value :> ( _ ch4 val )
    val key accum set-at
    stream ch4 stream-skip-ws :> ( _ ch5 )
    ch5 {
        { CHAR: , [ stream f depth accum stream-read-object-pairs ] }
        { CHAR: } [ stream f accum ] }
        [ drop json-error ]
    } case ;

:: stream-read-object ( stream depth -- stream ch' obj )
    depth 0 <= [ json-error ] when
    stream f stream-skip-ws :> ( _ ch1 )
    ch1 [ json-error ] unless
    ch1 CHAR: } = [
        stream f LH{ } clone
    ] [
        stream ch1 depth 1 - LH{ } clone stream-read-object-pairs
    ] if ;

:: stream-read-value ( stream ch depth -- stream ch' val )
    stream ch stream-skip-ws :> ( _ ch1 )
    ch1 [ json-error ] unless
    ch1 {
        { CHAR: \" [ stream f stream stream-read-string ] }
        { CHAR: [  [ stream depth stream-read-array ] }
        { CHAR: {  [ stream depth stream-read-object ] }
        { CHAR: t  [ "rue" stream json-expect stream f t ] }
        { CHAR: f  [ "alse" stream json-expect stream f f ] }
        { CHAR: n  [ "ull" stream json-expect stream f json-null ] }
        { CHAR: ]  [ json-error ] }
        { CHAR: }  [ json-error ] }
        { CHAR: ,  [ json-error ] }
        { CHAR: :  [ json-error ] }
        [ stream swap stream-read-number ]
    } case ;

:: (stream-read-jsons) ( stream ch accum -- objects )
    stream ch stream-skip-ws :> ( _ ch1 )
    ch1 [
        stream ch1 json-max-depth stream-read-value :> ( _ ch2 val )
        val accum push
        stream ch2 accum (stream-read-jsons)
    ] [
        accum
    ] if ;

! Direct string JSON parser

: str-skip-ws ( i str -- i' str )
    { fixnum string } declare
    2dup length < [
        2dup nth-unsafe json-ws? [ [ 1 + ] dip str-skip-ws ] when
    ] when ;

:: str-read-4hex ( i str -- i' str hex )
    i 4 + str length > [ json-error ] when
    i 4 + str
    i     str nth-unsafe json-hex-digit 12 shift
    i 1 + str nth-unsafe json-hex-digit 8 shift bitor
    i 2 + str nth-unsafe json-hex-digit 4 shift bitor
    i 3 + str nth-unsafe json-hex-digit bitor ;

:: str-read-unicode-escape ( i str -- i' str char )
    i str str-read-4hex :> ( i1 _ hex1 )
    hex1 first-surrogate? [
        i1 2 + str length > [ json-error ] when
        i1 str nth-unsafe CHAR: \\ =
        i1 1 + str nth-unsafe CHAR: u = and
        [ json-error ] unless
        i1 2 + str str-read-4hex :> ( i2 _ hex2 )
        hex2 second-surrogate? [ json-error ] unless
        i2 str hex1 hex2 decode-utf16-surrogate-pair
    ] [
        hex1 second-surrogate? [ json-error ] when
        i1 str hex1
    ] if ;

: str-read-escape ( i str -- i' str char )
    { fixnum string } declare
    2dup length >= [ json-error ] when
    2dup nth-unsafe [ [ 1 + ] dip ] dip {
        { CHAR: \" [ CHAR: \" ] }
        { CHAR: \\ [ CHAR: \\ ] }
        { CHAR: /  [ CHAR: / ] }
        { CHAR: b  [ CHAR: \b ] }
        { CHAR: f  [ CHAR: \f ] }
        { CHAR: n  [ CHAR: \n ] }
        { CHAR: r  [ CHAR: \r ] }
        { CHAR: t  [ CHAR: \t ] }
        { CHAR: u  [ str-read-unicode-escape ] }
        [ drop json-error ]
    } case ;

: str-scan-string-chunk ( i len str -- i' ch )
    { fixnum fixnum string } declare
    2over >= [ json-error ] when
    pick over nth-unsafe
    dup CHAR: \" = over CHAR: \\ = or [
        [ 2drop ] dip
    ] [
        dup 32 < [ json-error ] when
        drop [ 1 + ] 2dip str-scan-string-chunk
    ] if ;

:: (str-read-string-escaped) ( i str accum -- i' str string )
    i str length str str-scan-string-chunk :> ( j ch )
    j i > [ i j str <slice> accum push-all ] when
    ch CHAR: \" = [
        j 1 + str accum "" like
    ] [
        j 1 + str str-read-escape :> ( k _ esc )
        esc accum push
        k str accum (str-read-string-escaped)
    ] if ;

:: str-read-string ( i str -- i' str val )
    i str length str str-scan-string-chunk :> ( j ch )
    ch CHAR: \" = [
        j 1 + str i j str subseq
    ] [
        j i - 16 + <sbuf> :> accum
        j i > [ i j str <slice> accum push-all ] when
        j 1 + str str-read-escape :> ( k _ esc )
        esc accum push
        k str accum (str-read-string-escaped)
    ] if ;

: str-scan-token ( i len str -- i' )
    { fixnum fixnum string } declare
    2over < [
        pick over nth-unsafe json-delim? [
            2drop
        ] [
            [ 1 + ] 2dip str-scan-token
        ] if
    ] [ 2drop ] if ;

:: str-read-number-fallback ( start str -- i' str num )
    start str length str str-scan-token :> end
    end str start end str subseq parse-json-number ;

:: str-read-int-loop ( i len str acc digits -- i' acc digits )
    i len str acc digits { fixnum fixnum string fixnum fixnum } declare 3drop 2drop
    i len < digits 8 < and [
        i str nth-unsafe :> ch
        ch json-digit? [
            i 1 + len str acc 10 * ch CHAR: 0 - + digits 1 + str-read-int-loop
        ] [
            i acc digits
        ] if
    ] [
        i acc digits
    ] if ;

: json-num-end? ( ch -- ? )
    { fixnum } declare
    dup json-ws? [ drop t ] [
        dup CHAR: , = over CHAR: ] = or swap CHAR: } = or
    ] if ; inline

:: str-read-number ( start str -- i' str num )
    start str { fixnum string } declare 2drop
    str length :> len
    start str nth-unsafe :> first-ch
    first-ch CHAR: - = :> neg?
    neg? first-ch CHAR: + = or [ start 1 + ] [ start ] if :> pos
    pos len < [
        pos str nth-unsafe :> d0
        d0 json-digit? [
            d0 CHAR: 0 = [
                pos 1 + :> next-i
                next-i len >= [
                    next-i str neg? [ -0.0 ] [ 0 ] if
                ] [
                    next-i str nth-unsafe json-num-end? [
                        next-i str neg? [ -0.0 ] [ 0 ] if
                    ] [
                        start str str-read-number-fallback
                    ] if
                ] if
            ] [
                pos 1 + len str d0 CHAR: 0 - 1 str-read-int-loop :> ( end acc _ )
                end len >= [
                    end str neg? [ acc neg ] [ acc ] if
                ] [
                    end str nth-unsafe json-num-end? [
                        end str neg? [ acc neg ] [ acc ] if
                    ] [
                        start str str-read-number-fallback
                    ] if
                ] if
            ] if
        ] [
            start str str-read-number-fallback
        ] if
    ] [
        start str str-read-number-fallback
    ] if ;

DEFER: str-read-value

:: str-read-array-elements ( i str depth accum -- i' str array )
    i str depth { fixnum string fixnum } declare 3drop
    i str depth str-read-value :> ( i1 _ val )
    val accum push
    i1 str str-skip-ws drop :> i2
    i2 str length >= [ json-error ] when
    i2 str nth-unsafe {
        { CHAR: , [ i2 1 + str depth accum str-read-array-elements ] }
        { CHAR: ] [ i2 1 + str accum { } like ] }
        [ drop json-error ]
    } case ;

:: str-read-array ( i str depth -- i' str array )
    i str depth { fixnum string fixnum } declare 3drop
    depth 0 <= [ json-error ] when
    i str str-skip-ws drop :> i1
    i1 str length >= [ json-error ] when
    i1 str nth-unsafe CHAR: ] = [
        i1 1 + str { } clone
    ] [
        i1 str depth 1 - V{ } clone str-read-array-elements
    ] if ;

:: str-read-object-pairs ( i str depth accum -- i' str obj )
    i str depth { fixnum string fixnum } declare 3drop
    i str str-skip-ws drop :> i1
    i1 str length >= [ json-error ] when
    i1 str nth-unsafe CHAR: \" = [
        i1 1 + str str-read-string
    ] [
        json-allow-non-string-keys? get [ json-error ] unless
        i1 str depth str-read-value
    ] if :> ( i2 _ key )
    i2 str str-skip-ws drop :> i3
    i3 str length >= [ json-error ] when
    i3 str nth-unsafe CHAR: : = [ json-error ] unless
    i3 1 + str depth str-read-value :> ( i4 _ val )
    val key accum set-at
    i4 str str-skip-ws drop :> i5
    i5 str length >= [ json-error ] when
    i5 str nth-unsafe {
        { CHAR: , [ i5 1 + str depth accum str-read-object-pairs ] }
        { CHAR: } [ i5 1 + str accum ] }
        [ drop json-error ]
    } case ;

:: str-read-object ( i str depth -- i' str obj )
    i str depth { fixnum string fixnum } declare 3drop
    depth 0 <= [ json-error ] when
    i str str-skip-ws drop :> i1
    i1 str length >= [ json-error ] when
    i1 str nth-unsafe CHAR: } = [
        i1 1 + str LH{ } clone
    ] [
        i1 str depth 1 - LH{ } clone str-read-object-pairs
    ] if ;

:: str-read-value ( i str depth -- i' str val )
    i str depth { fixnum string fixnum } declare 3drop
    i str str-skip-ws drop :> i1
    i1 str length >= [ json-error ] when
    i1 str nth-unsafe {
        { CHAR: \" [ i1 1 + str str-read-string ] }
        { CHAR: [  [ i1 1 + str depth str-read-array ] }
        { CHAR: {  [ i1 1 + str depth str-read-object ] }
        { CHAR: t  [
            i1 4 + str length > [ json-error ] when
            i1 1 + str nth-unsafe CHAR: r =
            i1 2 + str nth-unsafe CHAR: u = and
            i1 3 + str nth-unsafe CHAR: e = and
            [ json-error ] unless
            i1 4 + str t
        ] }
        { CHAR: f  [
            i1 5 + str length > [ json-error ] when
            i1 1 + str nth-unsafe CHAR: a =
            i1 2 + str nth-unsafe CHAR: l = and
            i1 3 + str nth-unsafe CHAR: s = and
            i1 4 + str nth-unsafe CHAR: e = and
            [ json-error ] unless
            i1 5 + str f
        ] }
        { CHAR: n  [
            i1 4 + str length > [ json-error ] when
            i1 1 + str nth-unsafe CHAR: u =
            i1 2 + str nth-unsafe CHAR: l = and
            i1 3 + str nth-unsafe CHAR: l = and
            [ json-error ] unless
            i1 4 + str json-null
        ] }
        { CHAR: ]  [ json-error ] }
        { CHAR: }  [ json-error ] }
        { CHAR: ,  [ json-error ] }
        { CHAR: :  [ json-error ] }
        [ drop i1 str str-read-number ]
    } case ;

: get-json ( objects -- obj )
    dup length 1 = [ first ] [ json-error ] if ;

PRIVATE>

: stream-read-jsons ( stream -- objects )
    f V{ } clone (stream-read-jsons) ;

: read-jsons ( -- objects )
    input-stream get stream-read-jsons ;

:: stream-read-json ( stream -- object )
    stream f json-max-depth stream-read-value :> ( _ ch val )
    ch [ json-ws? [ json-error ] unless ] when*
    val ;

: read-json ( -- object )
    input-stream get stream-read-json ;

GENERIC: json> ( string -- object )

M: string json>
    [ 0 ] dip json-max-depth str-read-value [
        str-skip-ws length = [ json-error ] unless
    ] dip ;

SYMBOL: json-allow-fp-special?
f json-allow-fp-special? set-global

SYMBOL: json-friendly-keys?
f json-friendly-keys? set-global

SYMBOL: json-coerce-keys?
f json-coerce-keys? set-global

SYMBOL: json-escape-slashes?
f json-escape-slashes? set-global

SYMBOL: json-escape-unicode?
f json-escape-unicode? set-global

! Writes the object out to a stream in JSON format
GENERIC#: stream-write-json 1 ( obj stream -- )

: write-json ( obj -- )
    output-stream get stream-write-json ;

: >json ( obj -- string )
    ! Returns a string representing the factor object in JSON format
    [ write-json ] with-string-writer ;

M: f stream-write-json
    [ drop "false" ] [ stream-write ] bi* ;

M: t stream-write-json
    [ drop "true" ] [ stream-write ] bi* ;

M: json-null stream-write-json
    [ drop "null" ] [ stream-write ] bi* ;

<PRIVATE

: write-json-generic-escape-surrogate-pair ( stream char -- stream )
    0x10000 - [ encode-first ] [ encode-second ] bi
    "\\u%02x%02x\\u%02x%02x" sprintf over stream-write ;

: write-json-generic-escape-bmp ( stream char -- stream )
    "\\u%04x" sprintf over stream-write ;

: write-json-generic-escape ( stream char -- stream )
    dup 0xffff > [
        write-json-generic-escape-surrogate-pair
    ] [
        write-json-generic-escape-bmp
    ] if ;

: write-json-escaped-char ( stream ch -- stream )
    {
        { CHAR: \" [ "\\\"" over stream-write ] }
        { CHAR: \\ [ "\\\\" over stream-write ] }
        { CHAR: /  [ "\\/" over stream-write ] }
        { CHAR: \b [ "\\b" over stream-write ] }
        { CHAR: \f [ "\\f" over stream-write ] }
        { CHAR: \n [ "\\n" over stream-write ] }
        { CHAR: \r [ "\\r" over stream-write ] }
        { CHAR: \t [ "\\t" over stream-write ] }
        { 0x2028   [ "\\u2028" over stream-write ] }
        { 0x2029   [ "\\u2029" over stream-write ] }
        [ write-json-generic-escape ]
    } case ;

: scan-safe-json-default ( i len str -- i' )
    { fixnum fixnum string } declare
    2over < [
        pick over nth-unsafe
        dup 0x20 >= over 0x7e <= and [
            dup CHAR: \" = swap CHAR: \\ = or [
                2drop
            ] [
                [ 1 + ] 2dip scan-safe-json-default
            ] if
        ] [
            dup 0x80 >= [
                dup 0x2028 = over 0x2029 = or swap surrogate? or [
                    2drop
                ] [
                    [ 1 + ] 2dip scan-safe-json-default
                ] if
            ] [ drop 2drop ] if
        ] if
    ] [ 2drop ] if ;

:: json-safe-char? ( ch escape-slash? escape-unicode? -- ? )
    ch { fixnum } declare drop
    ch 0x20 >= ch 0x7e <= and [
        ch CHAR: \" = ch CHAR: \\ = or [
            f
        ] [
            ch CHAR: / = escape-slash? and not
        ] if
    ] [
        escape-unicode? [
            f
        ] [
            ch 0x20 < ch 0x7f = or
            ch 0x2028 = or ch 0x2029 = or
            ch surrogate? or not
        ] if
    ] if ; inline

:: scan-safe-json-run ( i len str escape-slash? escape-unicode? -- i' )
    i len str { fixnum fixnum string } declare 3drop
    escape-slash? escape-unicode? or [
        i len < [
            i str nth-unsafe escape-slash? escape-unicode? json-safe-char? [
                i 1 + len str escape-slash? escape-unicode? scan-safe-json-run
            ] [ i ] if
        ] [ i ] if
    ] [
        i len str scan-safe-json-default
    ] if ;

:: write-json-string-rest ( start len str stream escape-slash? escape-unicode? -- )
    start len str { fixnum fixnum string } declare 3drop
    start len str escape-slash? escape-unicode? scan-safe-json-run :> end
    end start > [
        start 0 = end len = and [
            str stream stream-write
        ] [
            start end str <slice> stream stream-write
        ] if
    ] when
    end len < [
        stream end str nth-unsafe write-json-escaped-char drop
        end 1 + len str stream escape-slash? escape-unicode? write-json-string-rest
    ] when ;

:: write-json-string ( str stream escape-slash? escape-unicode? -- )
    str { string } declare drop
    CHAR: \" stream stream-write1
    0 str length str stream escape-slash? escape-unicode? write-json-string-rest
    CHAR: \" stream stream-write1 ;

PRIVATE>

M: string stream-write-json
    json-escape-slashes? get json-escape-unicode? get write-json-string ;

M: integer stream-write-json
    [ number>string ] [ stream-write ] bi* ;

: float>json ( float -- string )
    dup fp-special? [
        json-allow-fp-special? get [ json-fp-special-error ] unless
        {
            { [ dup fp-nan? ] [ drop "NaN" ] }
            { [ dup 1/0. = ] [ drop "Infinity" ] }
            { [ dup -1/0. = ] [ drop "-Infinity" ] }
        } cond
    ] [
        number>string
    ] if ;

M: float stream-write-json
    [ float>json ] [ stream-write ] bi* ;

M: real stream-write-json
    [ >float float>json ] [ stream-write ] bi* ;

M: sequence stream-write-json
    CHAR: [ over stream-write1 swap
    over '[ CHAR: , _ stream-write1 ]
    pick '[ _ stream-write-json ] interleave
    CHAR: ] swap stream-write1 ;

<PRIVATE

TR: json-friendly "-" "_" ;

GENERIC: json-coerce ( obj -- str )
M: f json-coerce drop "false" ;
M: t json-coerce drop "true" ;
M: json-null json-coerce drop "null" ;
M: string json-coerce ;
M: word json-coerce name>> ;
M: integer json-coerce number>string ;
M: float json-coerce float>json ;
M: real json-coerce >float float>json ;

: plain-json-word? ( obj -- ? )
    dup word? [ dup t eq? swap json-null eq? or not ] [ drop f ] if ; inline

:: format-json-key ( key friendly? coerce? -- key' )
    key string? [
        key friendly? [ json-friendly ] when
    ] [
        key plain-json-word? [
            key name>> friendly? [ json-friendly ] when
        ] [
            key coerce? [ json-coerce ] when
        ] if
    ] if ; inline

:: write-json-assoc ( obj stream -- )
    CHAR: { stream stream-write1
    json-friendly-keys? get :> friendly?
    json-coerce-keys? get :> coerce?
    json-escape-slashes? get :> escape-slash?
    json-escape-unicode? get :> escape-unicode?
    t :> first?!
    obj [| k v |
        first? [ f first?! ] [ CHAR: , stream stream-write1 ] if
        k friendly? coerce? format-json-key
        dup string? [
            stream escape-slash? escape-unicode? write-json-string
        ] [
            stream stream-write-json
        ] if
        CHAR: : stream stream-write1
        v stream stream-write-json
    ] assoc-each
    CHAR: } stream stream-write1 ;

PRIVATE>

M: tuple stream-write-json
    [ <mirror> ] dip write-json-assoc ;

M: assoc stream-write-json write-json-assoc ;

M: word stream-write-json
    [ name>> ] dip stream-write-json ;

: ?>json ( obj -- json ) dup string? [ >json ] unless ;
: ?json> ( obj -- json/f ) f like [ json> ] ?call ;

: stream-read-jsonlines ( stream -- objects )
    [ [ json> , ] each-stream-line ] { } make ;

: read-jsonlines ( -- objects )
    input-stream get stream-read-jsonlines ;

GENERIC: jsonlines> ( string -- objects )

M: string jsonlines>
    [ read-jsonlines ] with-string-reader ;

: stream-write-jsonlines ( objects stream -- )
    [ stream-nl ] [ stream-write-json ] bi-curry interleave ;

: write-jsonlines ( objects -- )
    output-stream get stream-write-jsonlines ;

: >jsonlines ( objects -- string )
    [ write-jsonlines ] with-string-writer ;

: path>json ( path -- json )
    utf8 [ read-jsons get-json ] with-file-reader ;

: path>jsons ( path -- jsons )
    utf8 [ read-jsons ] with-file-reader ;

: json>path ( json path -- )
    utf8 [ write-json ] with-file-writer ;

: jsons>path ( jsons path -- )
    utf8 [ write-jsonlines ] with-file-writer ;

: rewrite-json-string ( string quot: ( json -- json' ) -- string )
    [ json> ] dip call >json ; inline

: rewrite-jsons-string ( string quot: ( jsons -- jsons' ) -- string )
    [ jsonlines> ] dip call >jsonlines ; inline

: rewrite-json-path ( path quot: ( json -- json' ) -- )
    [ [ path>json ] dip call ] keepd json>path ; inline

: rewrite-jsons-path ( path quot: ( jsons -- jsons' ) -- )
    [ [ path>jsons ] dip call ] keepd jsons>path ; inline

{ "json" "ui.tools" } "json.ui" require-when
