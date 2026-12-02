! Copyright (C) 2008, 2009 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: unicode tools.test namespaces strings unicode.case
unicode.case.private ;

{ "Hello How Are You? I’m Good" }
[ "hEllo how ARE yOU? I’m good" >title ] unit-test

{ "Hello How Are You?" }
[ "hEllo how ARE yOU?" >title ] unit-test

{ "FUSS" } [ "Fu\u0000DF" >upper ] unit-test

{ "\u0003C3a\u0003C2 \u0003C3\u0003C2 \u0003C3a\u0003C2" }
[ "\u0003A3A\u0003A3 \u0003A3\u0003A3 \u0003A3A\u0003A3" >lower ] unit-test

! Final_Sigma edge cases: must require preceding Cased, skip Case_Ignorable, and not alter lowercase sigma
{ "\u0003C3" } [ "\u0003A3" >lower ] unit-test
{ "1\u0003C3" } [ "1\u0003A3" >lower ] unit-test
{ "\u0003C3a\u0003C3" } [ "\u0003A3a\u0003C3" >lower ] unit-test
{ "a\u0003C2\u000301" } [ "A\u0003A3\u000301" >lower ] unit-test
{ "a\u0003C3'a" } [ "A\u0003A3'A" >lower ] unit-test

{ t }
[ "hello how are you?" lower? ] unit-test

[
    { f } [ locale get i-dot? ] unit-test
    { f } [ locale get lithuanian? ] unit-test
    "tr" locale set
    { t } [ locale get i-dot? ] unit-test
    { f } [ locale get lithuanian? ] unit-test
    { "i\u000131i \u000131jj" } [ "i\u000131I\u000307 IJj" >lower ] unit-test
    { "\u000130\u000131i Ijj" } [ "i\u000131I\u000307 IJj" >title ] unit-test
    { "\u000130II\u000307 IJJ" } [ "i\u000131I\u000307 IJj" >upper ] unit-test
    { "istanbul" } [ "\u000130stanbul" >lower ] unit-test
    { "i\u000323" } [ "I\u000323\u000307" >lower ] unit-test
    { "\u000130" } [ "i" >upper ] unit-test
    "lt" locale set
    { f } [ locale get i-dot? ] unit-test
    { t } [ locale get lithuanian? ] unit-test
    { "i" } [ "I" >lower ] unit-test
    { "ii" } [ "II" >lower ] unit-test
    { "j" } [ "J" >lower ] unit-test
    { "i\u000307\u000300" } [ 0xCC 1string nfd >lower ] unit-test
    { "i\u000307\u000300" } [ 0xCC 1string >lower ] unit-test
    { "\u00012f\u000307\u000300" } [ "\u00012E\u000300" >lower ] unit-test
    { "\u00012f" } [ 0x12E 1string nfd >lower nfc ] unit-test
    { "I\u000300" } [ "i\u000307\u000300" >upper ] unit-test
    { "I\u000300" } [ "i\u000307\u000300" >title ] unit-test
] with-scope

! Titlecase & capitalize edge cases
{ "" } [ "" capitalize ] unit-test
{ "_Hello" } [ "_hello" >title ] unit-test
{ "123Abc" } [ "123abc" >title ] unit-test
{ "\u0001C5abc" } [ "\u0001C6abc" >title ] unit-test
{ "\u0010D0" } [ "\u0010D0" >title ] unit-test

! Case folding (locale-independent, idempotent)
{ "ss" } [ "\u001E9E" >case-fold ] unit-test
{ "ss" } [ "\u0000DF" >case-fold ] unit-test
{ t } [ "\u001E9E" >case-fold case-fold? ] unit-test
{ t } [ "\u0003C3" case-fold? ] unit-test
{ "\u000131" } [ "\u000131" >case-fold ] unit-test
{ "\u0013A0" } [ "\u00AB70" >case-fold ] unit-test

{ t } [ "asdf" lower? ] unit-test
{ f } [ "asdF" lower? ] unit-test
{ t } [ "ASDF" upper? ] unit-test
{ f } [ "ASDf" upper? ] unit-test
