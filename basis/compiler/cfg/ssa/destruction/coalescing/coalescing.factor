USING: accessors arrays assocs combinators.short-circuit
compiler.cfg.def-use compiler.cfg.instructions
compiler.cfg.linearization compiler.cfg.registers
compiler.cfg.ssa.destruction.leaders
compiler.cfg.ssa.interference compiler.utilities
cpu.architecture fry kernel make namespaces sequences sets
sorting ;
IN: compiler.cfg.ssa.destruction.coalescing

: zip-scalar ( scalar seq -- pairs )
    [ 2array ] with map ;

SYMBOL: class-element-map

: value-of ( vreg -- value )
    dup insn-of dup ##tagged>integer? [ nip src>> ] [ drop ] if ;

: coalesce-elements ( merged follower leader -- )
    class-element-map get [ delete-at ] [ set-at ] bi-curry bi* ;

: coalesce-vregs ( merged follower leader -- )
    2dup swap leader-map get set-at coalesce-elements ;

: vregs-interfere? ( vreg1 vreg2 -- merged/f ? )
    class-element-map get '[ _ at ] bi@ sets-interfere? ;

ERROR: vregs-shouldn't-interfere vreg1 vreg2 ;

: try-eliminate-copy ( follower leader must? -- )
    -rot leaders 2dup = [ 3drop ] [
        2dup vregs-interfere? [
            drop rot [ vregs-shouldn't-interfere ] [ 2drop ] if
        ] [ -rot coalesce-vregs drop ] if
    ] if ;

: try-eliminate-copies ( pairs must? -- )
    '[ first2 _ try-eliminate-copy ] each ;

: initial-leaders ( insns -- leaders )
    H{ } clone [
        '[
            [ defs-vregs ] [ temp-vregs ] bi
            [ [ dup _ set-at ] each ] bi@
        ] each
    ] keep ;

: initial-class-elements ( -- class-elements )
    defs get [ [ dup dup value-of ] dip <vreg-info> 1array ] assoc-map ;

: init-coalescing ( insns -- )
    initial-leaders leader-map namespaces:set
    initial-class-elements class-element-map namespaces:set ;

GENERIC: coalesce-now ( insn -- )

M: insn coalesce-now drop ;

M: ##tagged>integer coalesce-now
    [ dst>> ] [ src>> ] bi t try-eliminate-copy ;

M: ##phi coalesce-now
    [ dst>> ] [ inputs>> values ] bi zip-scalar
    sort t try-eliminate-copies ;

: eliminatable-copy? ( vreg1 vreg2 -- ? )
    [ rep-of ] bi@ {
        [ [ reg-class-of ] same? ]
        [ [ rep-size ] same? ]
        [ [ tagged-rep? ] same? ]
    } 2&& ;

GENERIC: coalesce-later ( insn -- )

M: insn coalesce-later drop ;

M: alien-call-insn coalesce-later drop ;

M: vreg-insn coalesce-later
    dup defs-vregs ?first [
        swap uses-vregs ?first [ 2array , ] [ drop ] if*
    ] [ drop ] if* ;

M: ##copy coalesce-later
    [ dst>> ] [ src>> ] bi 2array , ;

M: ##parallel-copy coalesce-later
    values>> % ;

: coalesce-cfg ( cfg -- )
    cfg>insns-rpo dup init-coalescing
    [ [ [ coalesce-now ] [ coalesce-later ] bi ] each ] { } make
    [ first2 2dup eliminatable-copy? [ f try-eliminate-copy ] [ 2drop ] if ] each ;
