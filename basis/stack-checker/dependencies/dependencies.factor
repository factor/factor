! Copyright (C) 2009, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.

USING: accessors alien.c-types arrays assocs classes
classes.algebra classes.algebra.private classes.intersection
classes.maybe classes.predicate classes.tuple classes.union
combinators combinators.short-circuit generic hash-sets kernel
locals math namespaces sequences sets words ;

FROM: classes.tuple.private => tuple-layout ;
IN: stack-checker.dependencies

SYMBOL: dependencies

SYMBOLS: +effect+ +conditional+ +definition+ ;

: dependency-rank ( how -- n )
    {
        { +effect+ [ 0 ] }
        { +conditional+ [ 1 ] }
        { +definition+ [ 2 ] }
        [ drop -1 ]
    } case ; inline

: dependency>= ( how1 how2 -- ? )
    [ dependency-rank ] bi@ >= ;

: stronger-dependency? ( new old/f -- ? )
    dup [
        2dup eq? [ 2drop f ] [ [ dependency-rank ] bi@ > ] if
    ] [ 2drop t ] if ; inline

: depends-on ( word how -- )
    dependencies get [
        [ swap ] dip
        [ at ] 2keep
        [ dupd stronger-dependency? ] 2dip
        rot [
            over primitive? [ 3drop ] [ set-at ] if
        ] [ 3drop ] if
    ] [ 2drop ] if* ;

SYMBOL: conditional-dependencies

GENERIC: satisfied? ( dependency -- ? )

GENERIC: valid-classoid? ( obj -- ? )

M: class valid-classoid? drop t ;
M: maybe valid-classoid? class>> valid-classoid? ;
M: anonymous-union valid-classoid? members>> [ valid-classoid? ] all? ;
M: anonymous-intersection valid-classoid? participants>> [ valid-classoid? ] all? ;
M: anonymous-complement valid-classoid? class>> valid-classoid? ;
M: anonymous-predicate valid-classoid? class>> valid-classoid? ;
M: object valid-classoid? drop f ;

TUPLE: depends-on-class class metaclass superclass members participants predicate ;

<PRIVATE

: clone-if ( obj -- obj' ) dup [ clone ] when ; inline

: class-snapshot ( class -- metaclass superclass members participants predicate )
    {
        [ "metaclass" word-prop ]
        [ "superclass" word-prop ]
        [ "members" word-prop clone-if ]
        [ "participants" word-prop clone-if ]
        [ "predicate-definition" word-prop ]
    } cleave ;

: add-depends-on-class-definition ( class -- )
    conditional-dependencies get [
        [ dup class-snapshot depends-on-class boa ] dip adjoin
    ] [ drop ] if* ;

: composite-class? ( class -- ? )
    { [ union-class? ] [ intersection-class? ] [ predicate-class? ] } 1|| ; inline

GENERIC: (walk-class-dependencies) ( seen quot: ( class -- ) classoid -- )

:: walk-composite-components ( seen quot: ( class -- ) class -- )
    class {
        { [ dup union-class? ] [ class-members [ seen quot rot (walk-class-dependencies) ] each ] }
        { [ dup intersection-class? ] [ class-participants [ seen quot rot (walk-class-dependencies) ] each ] }
        { [ dup predicate-class? ] [ superclass-of seen quot rot (walk-class-dependencies) ] }
        [ drop ]
    } cond ;

M:: class (walk-class-dependencies) ( seen quot classoid -- )
    classoid seen in? [
        classoid seen adjoin
        classoid quot call( class -- )
        seen quot classoid walk-composite-components
    ] unless ;

M:: defining-class (walk-class-dependencies) ( seen quot classoid -- )
    classoid +definition+ depends-on ;

M:: maybe (walk-class-dependencies) ( seen quot classoid -- )
    seen quot classoid class>> (walk-class-dependencies) ;

M:: anonymous-union (walk-class-dependencies) ( seen quot classoid -- )
    classoid members>> [ seen quot rot (walk-class-dependencies) ] each ;

M:: anonymous-intersection (walk-class-dependencies) ( seen quot classoid -- )
    classoid participants>> [ seen quot rot (walk-class-dependencies) ] each ;

M:: anonymous-complement (walk-class-dependencies) ( seen quot classoid -- )
    seen quot classoid class>> (walk-class-dependencies) ;

M:: anonymous-predicate (walk-class-dependencies) ( seen quot classoid -- )
    seen quot classoid class>> (walk-class-dependencies) ;

M: object (walk-class-dependencies) 3drop ;

: walk-class-dependencies ( classoid quot: ( class -- ) -- )
    over { [ class? ] [ composite-class? not ] } 1&& [
        call( class -- )
    ] [
        HS{ } clone -rot swap (walk-class-dependencies)
    ] if ; inline

: add-conditional-class-dependency ( classoid -- )
    dependencies get [
        [ +conditional+ depends-on ] walk-class-dependencies
    ] [ drop ] if ;

SYMBOL: visited-c-types

PRIVATE>

M: depends-on-class satisfied?
    dup class>> class? [
        {
            [ [ class>> "metaclass" word-prop ] [ metaclass>> ] bi eq? ]
            [ [ class>> "superclass" word-prop ] [ superclass>> ] bi eq? ]
            [ [ class>> "members" word-prop ] [ members>> ] bi = ]
            [ [ class>> "participants" word-prop ] [ participants>> ] bi = ]
            [ [ class>> "predicate-definition" word-prop ] [ predicate>> ] bi = ]
        } 1&&
    ] [ drop f ] if ;

: add-depends-on-class ( classoid -- )
    dependencies get [
        [
            [ +conditional+ depends-on ]
            [ add-depends-on-class-definition ] bi
        ] walk-class-dependencies
    ] [ drop ] if ;

GENERIC: add-depends-on-c-type ( c-type -- )

M: object add-depends-on-c-type drop ;

M: void add-depends-on-c-type drop ;

<PRIVATE

:: (add-depends-on-c-type-word) ( word target -- )
    visited-c-types get [| seen |
        word seen in? [
            word seen adjoin
            target add-depends-on-c-type
        ] unless
    ] [
        HS{ } clone :> seen
        word seen adjoin
        seen visited-c-types [ target add-depends-on-c-type ] with-variable
    ] if* ;

PRIVATE>

M: c-type-word add-depends-on-c-type
    dependencies get [
        dup +definition+ depends-on
        dup "c-type" word-prop
        dup abstract-c-type? [ 2drop ] [ (add-depends-on-c-type-word) ] if
    ] [ drop ] if ;

M: array add-depends-on-c-type
    [
        {
            { [ dup c-type-word? ] [ add-depends-on-c-type ] }
            { [ dup word? ] [ +definition+ depends-on ] }
            { [ dup integer? ] [ drop ] }
            [ add-depends-on-c-type ]
        } cond
    ] each ;

M: pointer add-depends-on-c-type
    to>> add-depends-on-c-type ;

SYMBOL: generic-dependencies

: ?class-or ( class class/f -- class' )
    [ class-or ] when* ;

:: add-depends-on-generic ( class generic -- )
    generic-dependencies get [| deps |
        generic deps at [| old |
            class old class-or :> new
            new old eq? [ new generic deps set-at ] unless
        ] [
            class generic deps set-at
        ] if*
    ] when* ;

: add-conditional-dependency-1 ( a class -- )
    conditional-dependencies get [ [ boa ] dip adjoin ] [ 2drop ] if* ; inline

: add-conditional-dependency-2 ( a b class -- )
    conditional-dependencies get [ [ boa ] dip adjoin ] [ 3drop ] if* ; inline

: add-conditional-dependency-3 ( a b c class -- )
    conditional-dependencies get [ [ boa ] dip adjoin ] [ 4drop ] if* ; inline

TUPLE: depends-on-class-predicate class1 class2 result ;

: add-depends-on-class-predicate ( class1 class2 result -- )
    [ drop [ add-conditional-class-dependency ] bi@ ]
    [ depends-on-class-predicate add-conditional-dependency-3 ] 3bi ;

M: depends-on-class-predicate satisfied?
    {
        [ class1>> valid-classoid? ]
        [ class2>> valid-classoid? ]
        [ [ [ class1>> ] [ class2>> ] bi evaluate-class-predicate ] [ result>> ] bi eq? ]
    } 1&& ;

TUPLE: depends-on-instance-predicate object class result ;

: add-depends-on-instance-predicate ( object class result -- )
    [ drop nip add-conditional-class-dependency ]
    [ depends-on-instance-predicate add-conditional-dependency-3 ] 3bi ;

M: depends-on-instance-predicate satisfied?
    {
        [ class>> valid-classoid? ]
        [ [ [ object>> ] [ class>> ] bi instance? ] [ result>> ] bi eq? ]
    } 1&& ;

TUPLE: depends-on-next-method class generic next-method ;

: add-depends-on-next-method ( class generic next-method -- )
    [ drop [ add-conditional-class-dependency ] [ +conditional+ depends-on ] bi* ]
    [ depends-on-next-method add-conditional-dependency-3 ] 3bi ;

M: depends-on-next-method satisfied?
    {
        [ class>> valid-classoid? ]
        [ generic>> generic? ]
        [ [ [ class>> ] [ generic>> ] bi next-method ] [ next-method>> ] bi eq? ]
    } 1&& ;

TUPLE: depends-on-method class generic method ;

: add-depends-on-method ( class generic method -- )
    [ drop [ add-conditional-class-dependency ] [ +conditional+ depends-on ] bi* ]
    [ depends-on-method add-conditional-dependency-3 ] 3bi ;

M: depends-on-method satisfied?
    {
        [ class>> valid-classoid? ]
        [ generic>> generic? ]
        [ [ [ class>> ] [ generic>> ] bi method-for-class ] [ method>> ] bi eq? ]
    } 1&& ;

TUPLE: depends-on-tuple-layout class layout ;

: add-depends-on-tuple-layout ( class layout -- )
    [ drop +conditional+ depends-on ]
    [ depends-on-tuple-layout add-conditional-dependency-2 ] 2bi ;

M: depends-on-tuple-layout satisfied?
    [ class>> tuple-layout ] [ layout>> ] bi eq? ;

TUPLE: depends-on-struct-slots class slots ;

: add-depends-on-struct-slots ( class slots -- )
    [ drop +conditional+ depends-on ]
    [ depends-on-struct-slots add-conditional-dependency-2 ] 2bi ;

SLOT: fields

M: depends-on-struct-slots satisfied?
    ! Redefining or forgetting a struct can remove its class or C type.
    {
        [ class>> tuple-class? ]
        [ class>> "c-type" word-prop >boolean ]
        [ [ class>> "c-type" word-prop fields>> ] [ slots>> ] bi eq? ]
    } 1&& ;

TUPLE: depends-on-custom-inlining word quot ;

: add-depends-on-custom-inlining ( word quot -- )
    [ drop +conditional+ depends-on ]
    [ depends-on-custom-inlining add-conditional-dependency-2 ] 2bi ;

M: depends-on-custom-inlining satisfied?
    [ word>> "custom-inlining" word-prop ] [ quot>> ] bi eq? ;

TUPLE: depends-on-flushable word ;

: add-depends-on-flushable ( word -- )
    [ +conditional+ depends-on ]
    [ depends-on-flushable add-conditional-dependency-1 ] bi ;

M: depends-on-flushable satisfied?
    word>> flushable? ;

TUPLE: depends-on-final class ;

: add-depends-on-final ( word -- )
    [ +conditional+ depends-on ]
    [ depends-on-final add-conditional-dependency-1 ] bi ;

M: depends-on-final satisfied?
    class>> { [ class? ] [ final-class? ] } 1&& ;

: without-dependencies ( quot -- )
    [
        dependencies off
        generic-dependencies off
        conditional-dependencies off
        call
    ] with-scope ; inline
