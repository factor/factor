! Copyright (C) 2008 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors combinators kernel math math.order ;
IN: stack-checker.recursive-state.tree

! Persistent unbalanced hash tree using eq? comparison.
! We use this to speed up stack-checker.recursive-state.
! Perhaps this should go somewhere else

TUPLE: node value key hashcode left right ;

<PRIVATE

GENERIC: (lookup) ( key hash node -- value/f )

M: f (lookup) 3drop f ;

M: node (lookup)
    pick over key>> eq?
    [ 2nip value>> ]
    [
        2dup hashcode>> <=
        [ left>> ] [ right>> ] if (lookup)
    ] if ;

GENERIC: (store) ( value key hash node -- node' )

M: f (store) drop f f node boa ;

M: node (store)
    pick over key>> eq? [
        clone [ 2drop ] dip swap >>value
    ] [
        clone 2dup hashcode>> <=
        [ [ (store) ] change-left ]
        [ [ (store) ] change-right ] if
    ] if ;

: store-node ( tree1 node2 -- tree1' )
    swap [ [ value>> ] [ key>> ] [ hashcode>> ] tri ] dip (store) ;

PRIVATE>

: lookup ( key node -- value/f )
    [ dup hashcode ] dip (lookup) ;

: store ( value key node -- node' )
    [ dup hashcode ] dip (store) ;

GENERIC: merge-trees ( tree1 tree2 -- tree )

M: f merge-trees drop ;

M: node merge-trees
    {
        { [ over not ] [ nip ] }
        { [ 2dup eq? ] [ drop ] }
        [
            [ store-node ]
            [ nip left>> ]
            [ nip right>> ] 2tri
            [ merge-trees ] dip merge-trees
        ]
    } cond ;
