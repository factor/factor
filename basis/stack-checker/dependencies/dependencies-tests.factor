! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: alien.c-types alien.enums arrays classes.algebra.private
classes.mixin classes.predicate classes.union eval kernel
kernel.private macros math quotations stack-checker.dependencies
stack-checker.transforms strings tools.test ;
IN: stack-checker.dependencies.tests

! #declare on union & mixin classes (predicates, instance?, and math dispatch)
{ t f t t } [
    "USING: classes classes.union kernel.private math ; IN: stack-checker.dependencies.tests
    UNION: dep-u-dec fixnum ;
    : use-dep-u-dec ( x -- ? ) { dep-u-dec } declare fixnum? ;
    : use-dep-u-dec-math ( x -- y ) { dep-u-dec } declare 1 + ;
    : use-dep-u-dec-inst ( x -- ? ) { dep-u-dec } declare fixnum instance? ;" ( -- ) eval
    "USING: stack-checker.dependencies.tests ; 1 use-dep-u-dec" ( -- ? ) eval
    "USING: classes.union strings ; IN: stack-checker.dependencies.tests
    UNION: dep-u-dec string ;" ( -- ) eval
    "USING: continuations kernel stack-checker.dependencies.tests ;
    \"hi\" use-dep-u-dec
    [ \"hi\" use-dep-u-dec-math drop f ] [ drop t ] recover
    \"hi\" use-dep-u-dec-inst not" ( -- ? ? ? ) eval
] unit-test

{ t f t } [
    "USING: classes.mixin kernel.private math ; IN: stack-checker.dependencies.tests
    MIXIN: dep-m-dec
    INSTANCE: fixnum dep-m-dec
    : use-dep-m-dec ( x -- ? ) { dep-m-dec } declare fixnum? ;
    : use-dep-m-dec-math ( x -- y ) { dep-m-dec } declare 1 + ;" ( -- ) eval
    "USING: stack-checker.dependencies.tests ; 1 use-dep-m-dec" ( -- ? ) eval
    "USING: classes.mixin strings ; IN: stack-checker.dependencies.tests
    INSTANCE: string dep-m-dec" ( -- ) eval
    "USING: continuations kernel stack-checker.dependencies.tests ;
    \"hi\" use-dep-m-dec
    [ \"hi\" use-dep-m-dec-math drop f ] [ drop t ] recover" ( -- ? ? ) eval
] unit-test

! Transitive class dependencies (nested union & predicate superclass)
{ f f } [
    "USING: classes.predicate classes.union kernel math ; IN: stack-checker.dependencies.tests
    UNION: dep-u-in fixnum ;
    UNION: dep-u-out dep-u-in ;
    : check-dep-u-out ( x -- ? ) dup dep-u-out? [ fixnum? ] [ drop f ] if ;
    PREDICATE: dep-p-out < dep-u-in drop t ;
    : check-dep-p-out ( x -- ? ) dup dep-p-out? [ fixnum? ] [ drop f ] if ;" ( -- ) eval
    "USING: classes.union strings ; IN: stack-checker.dependencies.tests
    UNION: dep-u-in string ;" ( -- ) eval
    "USING: stack-checker.dependencies.tests ;
    \"hi\" check-dep-u-out \"hi\" check-dep-p-out" ( -- ? ? ) eval
] unit-test

! valid-classoid? checks nested anonymous classoids
{ t f } [
    "USING: classes.tuple ; IN: stack-checker.dependencies.tests
    TUPLE: dep-t-anon ;" ( -- ) eval
    "USING: arrays classes.algebra.private math stack-checker.dependencies
    stack-checker.dependencies.tests strings ;
    dep-t-anon string 2array <anonymous-union> fixnum f
    depends-on-class-predicate boa" ( -- dep ) eval
    dup satisfied? swap
    "USING: definitions ; IN: stack-checker.dependencies.tests
    FORGET: dep-t-anon" ( -- ) eval
    satisfied?
] unit-test

! Typedef chains, array typedefs, and enum base types
{ 4 40 4 8 80 8 } [
    "USING: alien.c-types alien.enums ; IN: stack-checker.dependencies.tests
    TYPEDEF: int dep-t1
    TYPEDEF: dep-t1 dep-t2
    : dep-size-t2 ( -- n ) dep-t2 heap-size ;
    : dep-size-arr-t2 ( -- n ) { dep-t2 10 } heap-size ;
    ENUM: dep-e-t1 < dep-t1 DEP-E0 ;
    : dep-size-e-t1 ( -- n ) dep-e-t1 heap-size ;" ( -- ) eval
    "USING: stack-checker.dependencies.tests ;
    dep-size-t2 dep-size-arr-t2 dep-size-e-t1" ( -- a b c ) eval
    "USING: alien.c-types ; IN: stack-checker.dependencies.tests
    TYPEDEF: longlong dep-t1" ( -- ) eval
    "USING: stack-checker.dependencies.tests ;
    dep-size-t2 dep-size-arr-t2 dep-size-e-t1" ( -- a b c ) eval
] unit-test

! Macro redefinition as normal word & define-transform invalidation
{ 1 2 11 110 } [
    "USING: macros math ; IN: stack-checker.dependencies.tests
    MACRO: dep-m-redef ( -- quot ) [ 1 ] ;
    : call-dep-m-redef ( -- x ) dep-m-redef ;
    : dep-tr-word ( x -- y ) 1 + ;
    : call-dep-tr-word ( -- y ) 10 dep-tr-word ;" ( -- ) eval
    "USING: stack-checker.dependencies.tests ; call-dep-m-redef" ( -- x ) eval
    "IN: stack-checker.dependencies.tests
    : dep-m-redef ( -- x ) 2 ;" ( -- ) eval
    "USING: stack-checker.dependencies.tests ; call-dep-m-redef call-dep-tr-word" ( -- x y ) eval
    "USING: math quotations stack-checker.transforms ; IN: stack-checker.dependencies.tests
    \\ dep-tr-word [ 100 + 1quotation ] 1 define-transform" ( -- ) eval
    "USING: stack-checker.dependencies.tests ; call-dep-tr-word" ( -- y ) eval
] unit-test
