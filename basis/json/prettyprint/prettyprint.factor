! Copyright (C) 2016 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: assocs io io.encodings.utf8 io.files io.streams.string
json json.private kernel locals math mirrors namespaces
sequences strings ;
IN: json.prettyprint

<PRIVATE
SYMBOL: indent-level
CONSTANT: nspaces 2
CONSTANT: spaces-buffer "                                                                "

GENERIC: pprint-json* ( obj -- )

: write-n-spaces ( n -- )
    dup 0 > [
        dup 64 <= [
            0 swap spaces-buffer <slice> write
        ] [
            spaces-buffer write 64 - write-n-spaces
        ] if
    ] [ drop ] if ;

: write-spaces ( -- )
    indent-level get nspaces * write-n-spaces ;

M: object pprint-json* write-json ;
M: real pprint-json* write-json ;
M: string pprint-json* write-json ;
M: f pprint-json* write-json ;

M: sequence pprint-json*
    [
        "[ ]" write
    ] [
        "[" print
        indent-level inc
        [ "," print ] [ write-spaces pprint-json* ] interleave nl
        indent-level dec
        write-spaces "]" write
    ] if-empty ;

M:: assoc pprint-json* ( obj -- )
    obj assoc-empty? [
        "{ }" write
    ] [
        "{" print
        indent-level inc
        json-friendly-keys? get :> friendly?
        json-coerce-keys? get :> coerce?
        t :> first?!
        obj [| k v |
            first? [ f first?! ] [ "," print ] if
            write-spaces
            k friendly? coerce? format-json-key pprint-json*
            ": " write
            v pprint-json*
        ] assoc-each nl
        indent-level dec
        write-spaces "}" write
    ] if ;

M: tuple pprint-json*
    <mirror> pprint-json* ;

PRIVATE>

: pprint-json ( obj -- )
    [ 0 indent-level ] dip '[ _ pprint-json* ] with-variable ;

: pprint-json>path ( json path -- ) utf8 [ pprint-json ] with-file-writer ;
: pprint-json>string ( json -- string ) [ pprint-json ] with-string-writer ;
: pprint-json-file ( path -- ) [ path>json ] [ pprint-json>path ] bi ;
