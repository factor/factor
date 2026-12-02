USING: arrays hashtables io io.encodings.utf8 io.files io.files.unique
io.streams.string json json.private kernel linked-assocs
literals math math.functions namespaces sequences strings
summary tools.test ;
IN: json.tests

! !!!!!!!!!!!!
! READER TESTS
! !!!!!!!!!!!!

{ f } [ "false" json> ] unit-test
{ t } [ "true" json> ] unit-test
{ json-null } [ "null" json> ] unit-test
{ 0 } [ "0" json> ] unit-test
{ -0.0 } [ "-0" json> ] unit-test
{ 102 } [ "102" json> ] unit-test
{ -102 } [ "-102" json> ] unit-test
{ 102 } [ "+102" json> ] unit-test
{ 1000.0 } [ "1.0e3" json> ] unit-test
{ 1000.0 } [ "10e2" json> ] unit-test
{ 102.0 } [ "102.0" json> ] unit-test
{ 102.5 } [ "102.5" json> ] unit-test
{ 102.5 } [ "102.50" json> ] unit-test
{ -10250.0 } [ "-102.5e2" json> ] unit-test
{ -10250.0 } [ "-102.5E+2" json> ] unit-test
{ -1.025 } [ "-102.5E-2" json> ] unit-test
{ 10.25 } [ "1025e-2" json> ] unit-test
{ 0.125 } [ "0.125" json> ] unit-test
{ -0.125 } [ "-0.125" json> ] unit-test
{ -0.00125 } [ "-0.125e-2" json> ] unit-test
{ -012.5 } [ "-0.125e+2" json> ] unit-test
{ 0.0 } [ "123e-10000000" json> ] unit-test

! not widely supported by javascript, but allowed in the grammar, and a nice
! feature to get
{ -0.0 } [ "-0.0" json> ] unit-test

{ " fuzzy  pickles " } [ "  \" fuzzy  pickles \" "  json> ] unit-test
{ "while 1:\n\tpass" } [ "  \"while 1:\\n\\tpass\" "  json> ] unit-test
! unicode is allowed in json
{ "ß∂¬ƒ˚∆" } [ "  \"ß∂¬ƒ˚∆\""  json> ] unit-test
${ { 8 9 10 12 13 34 47 92 } >string } [ " \"\\b\\t\\n\\f\\r\\\"\\/\\\\\" " json> ] unit-test
[ "\"\\q\"" json> ] [ json-error? ] must-fail-with
${ { 0xabcd } >string } [ " \"\\uaBCd\" " json> ] unit-test
{ "𝄞" } [ "\"\\ud834\\udd1e\"" json> ] unit-test

{ LH{ { "a" { } } { "b" 123 } } } [ "{\"a\":[],\"b\":123}" json> ] unit-test
{ { } } [ "[]" json> ] unit-test
{ { 1 "two" 3.0 } } [ " [1, \"two\", 3.0] " json> ] unit-test
{ LH{ } } [ "{}" json> ] unit-test

! the returned hashtable should be different every time
{ LH{ } } [ "key" "value" "{}" json> ?set-at "{}" json> nip ] unit-test

{ LH{ { "US$" 1.0 } { "EU€" 1.5 } } } [ " { \"US$\":1.00, \"EU\\u20AC\":1.50 } " json> ] unit-test
{ LH{
    { "fib" { 1 1 2 3 5 8 LH{ { "etc" "etc" } } } }
    { "prime" { 2 3 5 7 11 13 } }
} } [ " {
    \"fib\": [1, 1,  2,   3,     5,         8,
        { \"etc\":\"etc\" } ],
    \"prime\":
    [ 2,3,     5,7,
11,
13
]      }
" json> ] unit-test

{ 0 } [ "      0" json> ] unit-test
{ 0 } [ "0      " json> ] unit-test
{ 0 } [ "   0   " json> ] unit-test

{ V{ LH{ { "a" "b" } } LH{ { "c" "d" } } } }
[ "{\"a\": \"b\"} {\"c\": \"d\"}" [ read-jsons ] with-string-reader ] unit-test

{ LH{ { "a" "b" } } " {\"c\": \"d\"}" }
[ "{\"a\": \"b\"} {\"c\": \"d\"}" [ read-json read-contents ] with-string-reader ] unit-test

! empty objects are allowed as values in objects
{ LH{ { "foo" LH{ } } } } [ "{ \"foo\" : {}}" json> ] unit-test
! And arrays
{ { LH{ } } } [ "[{}]" json> ] unit-test

{
    "\0\x01\x02\x03\x04\x05\x06\a\b\t\n\v\f\r\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\e\x1c\x1d\x1e\x1f"
} [
    "\"\\u0000\\u0001\\u0002\\u0003\\u0004\\u0005\\u0006\\u0007\\b\\t\\n\\u000b\\f\\r\\u000e\\u000f\\u0010\\u0011\\u0012\\u0013\\u0014\\u0015\\u0016\\u0017\\u0018\\u0019\\u001a\\u001b\\u001c\\u001d\\u001e\\u001f\""
    json>
] unit-test

{ 1/0. } [ "Infinity" json> ] unit-test
{ -1/0. } [ "-Infinity" json> ] unit-test
{ t } [ "NaN" json> fp-nan? ] unit-test

[ "<!doctype html>\n<html>\n<head>\n   " json> ]
[ not-a-json-number? ] must-fail-with

! unclosed objects and mismatched brackets are not allowed
[ "[\"a\",
4
,1," json> ] must-fail

[ "[]]]" json> ]  must-fail

[ "{[: \"x\"}" json> ] must-fail

! !!!!!!!!!!!!
! WRITER TESTS
! !!!!!!!!!!!!

{ "false" } [ f >json ] unit-test
{ "true" } [ t >json ] unit-test
{ "null" } [ json-null >json ] unit-test
{ "0" } [ 0 >json ] unit-test
{ "102" } [ 102 >json ] unit-test
{ "-102" } [ -102 >json ] unit-test
{ "102.0" } [ 102.0 >json ] unit-test
{ "102.5" } [ 102.5 >json ] unit-test
{ "0.5" } [ 1/2 >json ] unit-test
{ "\"hello world\"" } [ "hello world" >json ] unit-test

{ "[1,\"two\",3.0]" } [ { 1 "two" 3.0 } >json ] unit-test
{ "{\"US$\":1.0,\"EU€\":1.5}" } [ LH{ { "US$" 1.0 } { "EU€" 1.5 } } >json ] unit-test

{ "\">json\"" } [ \ >json >json ] unit-test

{ { 0.5 } } [ { 1/2 } >json json> ] unit-test

TUPLE: person first-name age ;

{ "{\"first-name\":\"David\",\"age\":32}" }
[
    f json-friendly-keys?
    [ "David" 32 person boa >json ]
    with-variable
] unit-test

{ "{\"first_name\":\"David\",\"age\":32}" }
[
    t json-friendly-keys?
    [ "David" 32 person boa >json ]
    with-variable
] unit-test

{ "{\"1\":2,\"3\":4}" }
[ LH{ { "1" 2 } { "3" 4 } } >json ] unit-test

{ "{\"1\":2,\"3\":4}" }
[ t json-coerce-keys? [ LH{ { 1 2 } { 3 4 } } >json ] with-variable ] unit-test

{ "{\"\":4}" }
[ LH{ { "" 2 } { "" 4 } } >json ] unit-test

{ "{\"false\":2,\"true\":4,\"\":5}" }
[ t json-coerce-keys? [ LH{ { f 2 } { t 4 } { "" 5 } } >json ] with-variable ] unit-test

{ "{\"3.1\":3}" }
[ t json-coerce-keys? [ LH{ { 3.1 3 } } >json ] with-variable ] unit-test

{ "{\"null\":1}" }
[ t json-coerce-keys? [ LH{ { json-null 1 } } >json ] with-variable ] unit-test

{ "{\"Infinity\":1}" }
[ H{ { json-allow-fp-special? t } { json-coerce-keys? t } } [ LH{ { 1/0. 1 } } >json ] with-variables ] unit-test

{ "{\"-Infinity\":1}" }
[ H{ { json-allow-fp-special? t } { json-coerce-keys? t } } [ LH{ { -1/0. 1 } } >json ] with-variables ] unit-test

{ "{\"NaN\":1}" }
[ H{ { json-allow-fp-special? t } { json-coerce-keys? t } } [ LH{ { NAN: 333 1 } } >json ] with-variables ] unit-test

{
    "\"\\u0000\\u0001\\u0002\\u0003\\u0004\\u0005\\u0006\\u0007\\b\\t\\n\\u000b\\f\\r\\u000e\\u000f\\u0010\\u0011\\u0012\\u0013\\u0014\\u0015\\u0016\\u0017\\u0018\\u0019\\u001a\\u001b\\u001c\\u001d\\u001e\\u001f\""
} [
    "\0\x01\x02\x03\x04\x05\x06\a\b\t\n\v\f\r\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\e\x1c\x1d\x1e\x1f"
    >json
] unit-test

{ "\"\\ud834\\udd1e\"" }
[ t json-escape-unicode? [ "𝄞" >json ] with-variable ] unit-test

{ "\"\\ud800\\udc01\"" }
[ t json-escape-unicode? [ "𐀁" >json ] with-variable ] unit-test


{ t } [
    {
        LH{ { "foo" 1 } { "bar" 2 } }
        LH{ { "baz" 3 } { "qux" 4 } }
    } dup >jsonlines jsonlines> =
] unit-test

{ "6" } [ "[1,2,3]" [ sum ] rewrite-json-string ] unit-test
{ "9\n81" } [ "3\n9" [ [ sq ] map ] rewrite-jsons-string ] unit-test

{ "[1,2]" } [
    [
        "[1]" "test-json"
        [ utf8 set-file-contents ]
        [ [ { 2 } append ] rewrite-json-path ]
        [ utf8 file-contents ] tri
    ] cleanup-unique-directory
] unit-test

{ "121\n144" } [
    [
        "11\n12" "test-jsons"
        [ utf8 set-file-contents ]
        [ [ [ sq ] map ] rewrite-jsons-path ]
        [ utf8 file-contents ] tri
    ] cleanup-unique-directory
] unit-test

! !!!!!!!!!!!!!!!!!!!!!!!!!!!!!
! PARSER CONFORMANCE & STREAMING
! !!!!!!!!!!!!!!!!!!!!!!!!!!!!!

! stream-read-json with leading whitespace
{ LH{ { "a" 1 } } } [ " {\"a\":1}" [ read-json ] with-string-reader ] unit-test
{ LH{ { "a" 1 } } " {\"b\":2}" } [
    " {\"a\":1} {\"b\":2}" [ read-json read-contents ] with-string-reader
] unit-test
{ 123 } [ " 123" [ read-json ] with-string-reader ] unit-test
[ "" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "   " [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "123,456" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "123]456" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with

! unclosed containers in read-jsons
[ "{" [ read-jsons ] with-string-reader ] [ json-error? ] must-fail-with
[ "{\"a\":1" [ read-jsons ] with-string-reader ] [ json-error? ] must-fail-with
[ "[" [ read-jsons ] with-string-reader ] [ json-error? ] must-fail-with

! structural grammar validation (string and stream parsers)
[ "{[1}]" json> ] [ json-error? ] must-fail-with
[ "[{]" json> ] [ json-error? ] must-fail-with
[ "{]" json> ] [ json-error? ] must-fail-with
[ "[}" json> ] [ json-error? ] must-fail-with
[ "[1,2}" json> ] [ json-error? ] must-fail-with
[ "{\"a\":1]" json> ] [ json-error? ] must-fail-with
[ "[[1:2]]" json> ] [ json-error? ] must-fail-with
[ "{\"a\":[1:2]}" json> ] [ json-error? ] must-fail-with
[ "{\"a\":}" json> ] [ json-error? ] must-fail-with
[ "{\"a\":1,\"b\"}" json> ] [ json-error? ] must-fail-with
[ "{\"a\":1:2}" json> ] [ json-error? ] must-fail-with
[ "{\"a\":1,2}" json> ] [ json-error? ] must-fail-with
[ "{\"a\":1,\"b\",\"c\"}" json> ] [ json-error? ] must-fail-with
[ "[1,]" json> ] [ json-error? ] must-fail-with
[ "{\"a\":1,}" json> ] [ json-error? ] must-fail-with
[ "[,1]" json> ] [ json-error? ] must-fail-with
[ "[1,,2]" json> ] [ json-error? ] must-fail-with
[ "[1 2]" json> ] [ json-error? ] must-fail-with
[ "{\"a\":1 \"b\":2}" json> ] [ json-error? ] must-fail-with
[ "{\"a\" 1}" json> ] [ json-error? ] must-fail-with
[ "}" json> ] [ json-error? ] must-fail-with
[ "]" json> ] [ json-error? ] must-fail-with
[ "," json> ] [ json-error? ] must-fail-with
[ ":" json> ] [ json-error? ] must-fail-with
[ "" json> ] [ json-error? ] must-fail-with
[ "   " json> ] [ json-error? ] must-fail-with
[ "1 2" json> ] [ json-error? ] must-fail-with
[ "truefalse" json> ] [ json-error? ] must-fail-with
[ "\"a\"\"b\"" json> ] [ json-error? ] must-fail-with
{ LH{ { 3 30 } { 4 40 } { 5 50 } } } [ "{3:30,4:40,5:50}" json> ] unit-test
{ LH{ { 3 30 } { 4 40 } { 5 50 } } } [
    "{3:30,4:40,5:50}" [ read-json ] with-string-reader
] unit-test
[ f json-allow-non-string-keys? [ "{3:30}" json> ] with-variable ] [ json-error? ] must-fail-with
[ "{3:30,4}" json> ] [ json-error? ] must-fail-with
[ "{3:30,}" json> ] [ json-error? ] must-fail-with
[ "{[: \"x\"}" json> ] [ json-error? ] must-fail-with
[ 1005 CHAR: [ <string> 1005 CHAR: ] <string> append json> ] [ json-error? ] must-fail-with

! same structural checks via stream reader
[ "{[1}]" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "{\"a\":}" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "{\"a\":1,\"b\"}" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "[1,]" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "[1 2]" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ f json-allow-non-string-keys? [ "{3:30}" [ read-json ] with-string-reader ] with-variable ] [ json-error? ] must-fail-with

! string escapes, surrogates, and control chars
[ "\"a\nb\"" json> ] [ json-error? ] must-fail-with
[ "\"a\0b\"" json> ] [ json-error? ] must-fail-with
[ "\"a\tb\"" json> ] [ json-error? ] must-fail-with
[ "\"abc" json> ] [ json-error? ] must-fail-with
[ "\"abc\\" json> ] [ json-error? ] must-fail-with
[ "\"\\u-001\"" json> ] [ json-error? ] must-fail-with
[ "\"\\u+041\"" json> ] [ json-error? ] must-fail-with
[ "\"\\uZZZZ\"" json> ] [ json-error? ] must-fail-with
[ "\"\\u12\"" json> ] [ json-error? ] must-fail-with
[ "\"\\u 041\"" json> ] [ json-error? ] must-fail-with
[ "\"\\u" json> ] [ json-error? ] must-fail-with
[ "\"\\ud800\\u0041\"" json> ] [ json-error? ] must-fail-with
[ "\"\\ud800\\ud800\"" json> ] [ json-error? ] must-fail-with
[ "\"\\ud800\\uZZZZ\"" json> ] [ json-error? ] must-fail-with
[ "\"\\ud800\\u\"" json> ] [ json-error? ] must-fail-with
[ "\"\\ud800\\udc\"" json> ] [ json-error? ] must-fail-with
[ "\"\\ud800\"" json> ] [ json-error? ] must-fail-with
[ "\"\\udc00\"" json> ] [ json-error? ] must-fail-with

[ "\"a\nb\"" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "\"\\u-001\"" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "\"\\ud800\\u0041\"" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with
[ "\"\\udc00\"" [ read-json ] with-string-reader ] [ json-error? ] must-fail-with

{ "a\nb€𝄞A" } [ "\"a\\nb€\\ud834\\udd1e\\u0041\"" json> ] unit-test
{ "a\nb€𝄞A" } [ "\"a\\nb€\\ud834\\udd1e\\u0041\"" [ read-json ] with-string-reader ] unit-test
{ "" } [ "\"\"" json> ] unit-test
{ "\n" } [ "\"\\n\"" json> ] unit-test

! number grammar validation
[ "1/2" json> ] [ not-a-json-number? ] must-fail-with
[ "-1/2" json> ] [ not-a-json-number? ] must-fail-with
[ "0x10" json> ] [ not-a-json-number? ] must-fail-with
[ "0b10" json> ] [ not-a-json-number? ] must-fail-with
[ "0o10" json> ] [ not-a-json-number? ] must-fail-with
[ "0x1p4" json> ] [ not-a-json-number? ] must-fail-with
[ "01" json> ] [ not-a-json-number? ] must-fail-with
[ "-01" json> ] [ not-a-json-number? ] must-fail-with
[ ".5" json> ] [ not-a-json-number? ] must-fail-with
[ "1." json> ] [ not-a-json-number? ] must-fail-with
[ "1e" json> ] [ not-a-json-number? ] must-fail-with
[ "1e+" json> ] [ not-a-json-number? ] must-fail-with
[ "123true" json> ] [ not-a-json-number? ] must-fail-with
[ "123[4]" json> ] [ not-a-json-number? ] must-fail-with
[ "1/2" [ read-json ] with-string-reader ] [ not-a-json-number? ] must-fail-with
[ "01" [ read-json ] with-string-reader ] [ not-a-json-number? ] must-fail-with

{ 99999999 } [ "99999999" json> ] unit-test
{ 100000000 } [ "100000000" json> ] unit-test
{ -99999999 } [ "-99999999" json> ] unit-test
{ 99999999999999999999999999999999 } [ "99999999999999999999999999999999" json> ] unit-test

! writer edge cases
[ 10 400 ^ 3 / >json ] [ json-fp-special-error? ] must-fail-with
[ 10 400 ^ neg 3 / >json ] [ json-fp-special-error? ] must-fail-with
{ "Infinity" } [ t json-allow-fp-special? [ 10 400 ^ 3 / >json ] with-variable ] unit-test
{ "-Infinity" } [ t json-allow-fp-special? [ 10 400 ^ neg 3 / >json ] with-variable ] unit-test
[ t json-coerce-keys? [ 10 400 ^ 3 / 1 2array 1array >hashtable >json ] with-variable ]
[ json-fp-special-error? ] must-fail-with
{ "{\"Infinity\":1}" } [
    H{ { json-allow-fp-special? t } { json-coerce-keys? t } }
    [ 10 400 ^ 3 / 1 2array 1array >hashtable >json ] with-variables
] unit-test

{ "{\"+\":2}" } [
    t json-coerce-keys? [ \ + 2 2array 1array >hashtable >json ] with-variable
] unit-test
{ "{\"json_null>f\":2}" } [
    t json-friendly-keys? [ \ json-null>f 2 2array 1array >hashtable >json ] with-variable
] unit-test
{ "{\"-1\":2}" } [
    H{ { json-friendly-keys? t } { json-coerce-keys? t } }
    [ H{ { -1 2 } } >json ] with-variables
] unit-test

{ "JSON serialization: illegal float: 1/0." } [
    1/0. \ json-fp-special-error boa summary
] unit-test

{ "\"\\ud800\"" } [ { 0xd800 } >string >json ] unit-test
{ "\"a/b\"" } [ "a/b" >json ] unit-test
{ "\"a\\/b\"" } [ t json-escape-slashes? [ "a/b" >json ] with-variable ] unit-test
{ "\"a\\u2028b\\u2029c\"" } [ { CHAR: a 0x2028 CHAR: b 0x2029 CHAR: c } >string >json ] unit-test
