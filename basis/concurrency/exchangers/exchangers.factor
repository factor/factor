! Copyright (C) 2008, 2010 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors kernel threads ;
IN: concurrency.exchangers

! Motivated by
! https://java.sun.com/j2se/1.5.0/docs/api/java/util/concurrent/Exchanger.html

TUPLE: exchanger thread object ;

: <exchanger> ( -- exchanger )
    f f exchanger boa ;

: exchange ( obj exchanger -- newobj )
    dup thread>> [
        swap [ object>> ] [ f >>thread f >>object drop ] bi
        [ resume-with ] dip
    ] [
        swap >>object self >>thread drop
        "exchange" suspend
    ] if* ;
