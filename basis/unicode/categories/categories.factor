! Copyright (C) 2008 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs classes.parser classes.predicate fry
kernel math math.bitwise parser sequences splitting unicode.data
unicode.data.private ;
IN: unicode.categories

! For use in CATEGORY:
SYMBOLS: Cn Lu Ll Lt Lm Lo Mn Mc Me Nd Nl No Pc Pd Ps Pe Pi Pf Po Sm Sc Sk So Zs Zl Zp Cc Cf Cs Co | ;

<PRIVATE

: categories>mask ( tokens -- mask )
    0 [ name>> categories-map at 2^ bitor ] reduce ;

: [category] ( mask code/f -- quot )
    [ '[ dup _ swap category-num bit? [ drop t ] _ if ] ]
    [ '[ _ swap category-num bit? ] ] if* ;

: integer-predicate-class ( word predicate -- )
    integer swap define-predicate-class ;

: define-category ( word mask code/f -- )
    [category] integer-predicate-class ;

: define-not-category ( word mask code/f -- )
    [category] [ not ] compose integer-predicate-class ;

: parse-category ( -- word mask code/f )
    scan-new-class \ ; parse-until { | } split1
    [ categories>mask ]
    [ [ [ ] like ] [ f ] if* ] bi* ;

PRIVATE>

SYNTAX: CATEGORY: parse-category define-category ;

SYNTAX: CATEGORY-NOT: parse-category define-not-category ;
