! Copyright (C) 2004, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: classes effects io kernel quotations stack-checker.backend
stack-checker.inlining stack-checker.known-words
stack-checker.transforms stack-checker.visitor.dummy words ;
IN: stack-checker

: infer ( quot -- effect )
    callable check-instance
    dup word? [ 1quotation ] when
    [ infer-quot-here ] with-infer drop ;

: infer. ( quot -- )
    ! Safe to call from inference transforms.
    infer effect>string print ;

M: callable stack-effect infer ;
