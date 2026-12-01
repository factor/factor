! Copyright (C) 2008 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors alien.c-types alien.syntax classes.struct kernel
math math.order sequences system unix.types vocabs ;
IN: unix.time

! Platform typedefs may be pending refresh while unix.types is already loaded.
<< "unix.types." os name>> append require >>

STRUCT: timeval
    { sec time_t }
    { usec suseconds_t } ;

STRUCT: timespec
    { sec time_t }
    { nsec long } ;

: <timeval> ( sec usec -- timeval )
    timeval new
        swap >>usec
        swap >>sec ; inline

: make-timeval ( us -- timeval )
    [ timeval new ] dip 0 max [
        1000000 /mod [ 0x7fffffff min >>sec ] [ >>usec ] bi*
    ] unless-zero ;

: make-timespec ( nanos -- timespec )
    [ timespec new ] dip 0 max [
        1000000000 /mod [ 0x7fffffff min >>sec ] [ >>nsec ] bi*
    ] unless-zero ;

STRUCT: timezone
    { minuteswest int }
    { dsttime int } ;

STRUCT: tm
    { sec int }
    { min int }
    { hour int }
    { mday int }
    { mon int }
    { year int }
    { wday int }
    { yday int }
    { isdst int }
    { gmtoff long }
    { zone c-string } ;

FUNCTION: time_t time ( time_t* t )
FUNCTION: tm* localtime ( time_t* clock )
FUNCTION: int gettimeofday ( timeval* TP, void* TZP )
FUNCTION: int settimeofday ( timeval* TP, timezone* TZP )
FUNCTION: int adjtime ( timeval* delta, timeval* olddelta )
