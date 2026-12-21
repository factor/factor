! Copyright (C) 2026 Doug Coleman.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors assocs combinators combinators.short-circuit
compiler.cfg.def-use compiler.cfg.instructions
compiler.cfg.linear-scan.live-intervals compiler.cfg.registers
compiler.cfg.rpo compiler.cfg.ssa.destruction.leaders cpu.architecture
kernel locals make math math.order namespaces sequences ;
IN: compiler.cfg.register-allocation.rematerialization

! Enabled by default; bind to f in a dynamic scope to disable rematerialization.
SYMBOL: rematerialize-constants?
t rematerialize-constants? set-global
SYMBOL: rematerialization-recipes
SYMBOL: rematerialization-statistics
SYMBOL: rematerialization-observer

! A recipe is a location with no storage. Keep the original instruction
! identity so the optional value-flow verifier can preserve SSA provenance.
TUPLE: constant-recipe vreg kind val rep original-insn ;

: cheap-integer? ( obj -- ? )
    dup integer? [ -32768 32767 between? ] [ drop f ] if ;

: rematerialization-of ( vreg -- recipe/f )
    rematerialize-constants? get
    [ rematerialization-recipes get at ] [ drop f ] if ;

CONSTANT: empty-recipes H{ }

: constant-candidate? ( insn -- ? )
    {
        [ ##load-integer? ]
        [ ##load-tagged? ]
        [ ##load-reference? ]
        [ ##zero-vector? ]
        [ ##fill-vector? ]
    } 1|| ; inline

:: insn>constant-recipe ( insn vreg key -- recipe/f )
    vreg rep-of :> rep
    {
        { [ insn ##load-integer? ] [
            insn val>> cheap-integer? rep int-rep eq? and [
                key \ ##load-integer insn val>> rep insn constant-recipe boa
            ] [ f ] if
        ] }
        { [ insn ##load-tagged? ] [
            insn val>> cheap-integer? rep tagged-rep eq? and [
                key \ ##load-tagged insn val>> rep insn constant-recipe boa
            ] [ f ] if
        ] }
        { [ insn ##load-reference? ] [
            insn obj>> not rep tagged-rep eq? and [
                key \ ##load-reference f rep insn constant-recipe boa
            ] [ f ] if
        ] }
        { [ insn ##zero-vector? ] [
            rep insn rep>> eq? [
                key \ ##zero-vector f rep insn constant-recipe boa
            ] [ f ] if
        ] }
        { [ insn ##fill-vector? ] [
            rep insn rep>> eq? [
                key \ ##fill-vector f rep insn constant-recipe boa
            ] [ f ] if
        ] }
        [ f ]
    } cond ;

:: record-constant-definition ( insn definitions -- definitions' )
    insn constant-candidate? [
        insn dst>> :> vreg
        vreg leader :> key
        definitions [
            key definitions key? [
                f key definitions set-at definitions
            ] [
                insn vreg key insn>constant-recipe [
                    key definitions set-at
                ] when* definitions
            ] if
        ] [
            insn vreg key insn>constant-recipe [
                H{ } clone [ key swap set-at ] keep
            ] [ f ] if*
        ] if
    ] [ definitions ] if ;

:: reject-rematerialization ( vregs definitions -- )
    vregs [
        leader dup definitions at [ f swap definitions set-at ] [ drop ] if
    ] each ;

:: reject-unsafe-constants ( insn definitions -- )
    ! Reject any leader that has another definition besides its recipe insn.
    insn defs-vregs [| vreg |
        vreg leader :> key
        key definitions at [| recipe |
            insn recipe original-insn>> eq? [
                f key definitions set-at
            ] unless
        ] when*
    ] each
    ! A memory operand is an ABI requirement, not an allocator spill.
    insn clobber-insn? [
        insn uses-vregs definitions reject-rematerialization
    ] when
    ! Phi edge destinations can require memory-to-memory moves. Leave those
    ! values on the ordinary spilling path, including chordal SSA edges.
    insn ##phi? [
        insn uses-vregs definitions reject-rematerialization
    ] when
    insn uses-vregs [| vreg |
        vreg leader :> key
        key definitions at [| recipe |
            vreg rep-of recipe rep>> eq? [
                f key definitions set-at
            ] unless
        ] when*
    ] each
    ! Never infer pointer safety from the representation alone; any vreg
    ! named in a GC map must retain its concrete spill slot.
    insn gc-map-insn? [
        insn gc-map>> :> map
        map gc-roots>> definitions reject-rematerialization
        map derived-roots>> [ keys ] [ values ] bi append
        definitions reject-rematerialization
    ] when ;

:: prepare-rematerialization ( cfg -- )
    f rematerialization-statistics set
    rematerialize-constants? get [
        f :> definitions!
        cfg [
            instructions>> [
                definitions record-constant-definition definitions!
            ] each
        ] each-basic-block
        definitions [
            definitions values [ >boolean ] any? [
                H{ { "loads" 0 } } clone rematerialization-statistics set
                cfg [
                    instructions>> [ definitions reject-unsafe-constants ] each
                ] each-basic-block
                definitions [ nip >boolean ] assoc-filter!
            ] [ empty-recipes ] if
        ] [ empty-recipes ] if
    ] [ f ] if rematerialization-recipes set ;

: rematerialization-count ( -- n )
    rematerialization-statistics get "loads" of 0 or ;

: recipe>insn ( recipe reg -- insn )
    swap {
        { [ dup kind>> \ ##load-integer eq? ] [ val>> ##load-integer new-insn ] }
        { [ dup kind>> \ ##load-tagged eq? ] [ val>> ##load-tagged new-insn ] }
        { [ dup kind>> \ ##load-reference eq? ] [ val>> ##load-reference new-insn ] }
        { [ dup kind>> \ ##zero-vector eq? ] [ rep>> ##zero-vector new-insn ] }
        { [ dup kind>> \ ##fill-vector eq? ] [ rep>> ##fill-vector new-insn ] }
    } cond ;

:: make-rematerialization ( recipe reg -- insn )
    recipe reg recipe>insn :> insn
    rematerialization-observer get [
        recipe original-insn>> insn rot call( original insn -- )
    ] when*
    rematerialization-statistics get [
        H{ { "loads" 0 } } clone dup rematerialization-statistics set
    ] unless* "loads" swap inc-at
    insn ;

: emit-rematerialization ( recipe reg -- )
    make-rematerialization , ;
