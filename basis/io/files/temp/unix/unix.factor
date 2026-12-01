! Copyright (C) 2012 Joe Groff.
! See https://factorcode.org/license.txt for BSD license.
USING: environment io.files.temp io.pathnames kernel math.parser
sequences system unix.ffi vocabs xdg ;
IN: io.files.temp.unix

M: unix default-temp-directory
    "TMPDIR" os-env [
        "/tmp" "factor-temp-" getuid number>string append append-path
    ] [
        "factor-temp" append-path
    ] if-empty ;

M: unix default-cache-directory
    xdg-cache-home "factor" append-path absolute-path ;

os macos? [ "io.files.temp.macos" require ] when
