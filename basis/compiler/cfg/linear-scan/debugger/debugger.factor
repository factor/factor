! Copyright (C) 2008, 2009 Slava Pestov.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs compiler.cfg.linear-scan.allocation
compiler.cfg.linear-scan.live-intervals kernel namespaces
sequences ;
IN: compiler.cfg.linear-scan.debugger

: check-linear-scan ( live-intervals machine-registers -- )
    [
        [ clone ] map dup [ [ vreg>> ] keep ] H{ } map>assoc
        live-intervals set
    ] dip
    allocate-registers drop ;
