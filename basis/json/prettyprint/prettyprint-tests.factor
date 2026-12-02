! Copyright (C) 2016 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: arrays hashtables json json.prettyprint kernel
linked-assocs math namespaces sequences strings tools.test ;
IN: json.prettyprint.tests

{
"{
  \"a\": 3
}"
} [
    "{\"a\":3}" json> pprint-json>string
] unit-test

{ "{ }" } [ "{ }" json> pprint-json>string ] unit-test
{ "[ ]" } [ "[ ]" json> pprint-json>string ] unit-test
{ "null" } [ "null" json> pprint-json>string ] unit-test
{ "false" } [ "false" json> pprint-json>string ] unit-test
{ "3" } [ "3" json> pprint-json>string ] unit-test
{ "0.5" } [ 1/2 pprint-json>string ] unit-test
{ "[
  3,
  4,
  5
]" } [ "[3,4,5]" json> pprint-json>string ] unit-test

{ "{
  3: 30,
  4: 40,
  5: 50
}" } [ LH{ { 3 30 } { 4 40 } { 5 50 } } pprint-json>string ] unit-test

{ "{
  \"3\": 30,
  \"4\": 40
}" } [
    t json-coerce-keys?
    [ LH{ { 3 30 } { 4 40 } } pprint-json>string ] with-variable
] unit-test

{ "{
  \"first_name\": \"Ada\"
}" } [
    t json-friendly-keys?
    [ H{ { "first-name" "Ada" } } pprint-json>string ] with-variable
] unit-test

TUPLE: pprint-point x-val y-val ;
TUPLE: pprint-empty ;

{ "{
  \"x-val\": 1,
  \"y-val\": 2
}" } [ 1 2 pprint-point boa pprint-json>string ] unit-test

{ "{
  \"x_val\": 1,
  \"y_val\": 2
}" } [
    t json-friendly-keys?
    [ 1 2 pprint-point boa pprint-json>string ] with-variable
] unit-test

{ "{ }" } [ pprint-empty new pprint-json>string ] unit-test

! indentation > 64 spaces (depth 35 => 70 spaces)
{ t } [
    70 CHAR: \s <string> "1" append
    1 35 [ 1array ] times pprint-json>string subseq?
] unit-test
