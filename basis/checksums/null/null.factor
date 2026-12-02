USING: byte-arrays byte-vectors checksums kernel ;
IN: checksums.null

SINGLETON: null

INSTANCE: null checksum

M: null checksum-bytes
    drop dup byte-vector? [ >byte-array ] [ clone ] if ;
