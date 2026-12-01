! Copyright (C) 2009 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: alien.c-types alien.data classes.struct fry
io.directories io.directories.unix kernel libc math sequences
system unix.ffi ;
IN: io.directories.unix.linux

: next-dirent ( DIR* -- dirent*/f )
    0 set-errno readdir64 [
        errno [ (throw-errno) ] unless-zero f
    ] unless* ; inline

M: linux (directory-entries)
    [
        '[ _ next-dirent dup ] [ >directory-entry ] produce nip
    ] with-unix-directory ;
