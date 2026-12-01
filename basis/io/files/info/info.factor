! Copyright (C) 2008 Doug Coleman, Eduardo Cavazos.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs combinators combinators.short-circuit
continuations io.files io.files.types io.pathnames kernel math
strings system vocabs ;
IN: io.files.info

! File info
TUPLE: file-info-tuple type size size-on-disk permissions created modified
accessed ;

HOOK: file-info os ( path -- info )

: ?file-info ( path -- info/f )
    dup file-exists? [ file-info ] [ drop f ] if ;

HOOK: link-info os ( path -- info )

: ?link-info ( path -- info/f )
    [ link-info ] [ 2drop f ] recover ;

<PRIVATE

: >file-info ( path/info -- info )
    dup { [ string? ] [ pathname? ] } 1|| [ file-info ] when ;

: >link-info ( path/info -- info )
    dup { [ string? ] [ pathname? ] } 1|| [ link-info ] when ;

PRIVATE>

: directory? ( path/info -- ? )
    [ >file-info type>> +directory+ = ] ?call ;

: regular-file? ( path/info -- ? )
    [ >file-info type>> +regular-file+ = ] ?call ;

! Use link-info here so we don't dereference the link. Otherwise we always
! return f (or throw).
: symbolic-link? ( path/info -- ? )
    [ >link-info type>> +symbolic-link+ = ] ?call ;

! TODO: this will return t on compressed filesystems, even if the file is
! dense, and may incorrectly return f on sparse files stored on filesystems
! with replication.
: sparse-file? ( path/info -- ? )
    [ >file-info [ size-on-disk>> ] [ size>> ] bi < ] ?call ;

! File systems
HOOK: file-systems os ( -- array )

TUPLE: file-system-info-tuple device-name mount-point type
available-space free-space used-space total-space ;

HOOK: file-system-info os ( path -- file-system-info )

HOOK: file-readable? os ( path -- ? )
HOOK: file-writable? os ( path -- ? )
HOOK: file-executable? os ( path -- ? )

HOOK: mount-points os ( -- assoc )

M: object mount-points
    file-systems [ [ mount-point>> ] keep ] H{ } map>assoc ;

: (find-mount-point) ( path assoc -- object )
    [ resolve-symlinks canonicalize-path-full ] dip
    2dup at* [
        2nip
    ] [
        drop over dup parent-directory = [
            2drop f
        ] [
            [ parent-directory ] dip (find-mount-point)
        ] if
    ] if ;

: find-mount-point ( path -- object )
    mount-points (find-mount-point) ;

{
    { [ os unix? ] [ "io.files.info.unix" ] }
    { [ os windows? ] [ "io.files.info.windows" ] }
} cond require
