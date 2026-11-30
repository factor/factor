! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: assocs arrays namespaces sequences kernel locals definitions
math effects accessors words classes.algebra
compiler.units stack-checker.values stack-checker.visitor
stack-checker.errors ;
IN: stack-checker.state

SYMBOL: terminated?

SYMBOL: input-count
SYMBOL: inner-d-index
SYMBOL: effect-scope
SYMBOL: current-recursive
SYMBOL: known-value-undo

DEFER: commit-literals

SYMBOL: (meta-d)
SYMBOL: (meta-r)

: meta-d ( -- stack ) commit-literals (meta-d) get ;

: meta-r ( -- stack ) (meta-r) get ;

SYMBOL: literals

: (push-literal) ( obj -- )
    dup <literal> make-known
    [ nip (meta-d) get push ] [ #push, ] 2bi ;

:: commit-literals ( -- )
    literals get :> lits
    lits empty? [
        (meta-d) get :> d
        stack-visitor get [
            lits [ dup <literal> make-known [ nip d push ] [ #push, ] 2bi ] each
        ] [
            lits [ <literal> make-known d push ] each
        ] if
        lits delete-all
    ] unless ;

: current-stack-height ( -- n )
    meta-d length input-count get - ;

: current-effect ( -- effect )
    input-count get "x" <array>
    meta-d length "x" <array>
    terminated? get <terminated-effect> ;

: check-effect ( required-effect -- )
    [ current-effect ] dip 2dup effect<= [ 2drop ] [ effect-error ] if ;

: init-inference ( -- )
    terminated? off
    V{ } clone (meta-d) set
    V{ } clone (meta-r) set
    V{ } clone literals set
    0 input-count set
    0 inner-d-index set
    known-value-undo off ;
