USING: help.markup help.syntax ;
IN: compiler.cfg.register-allocation.ssa.liveness

ARTICLE: "compiler.cfg.register-allocation.ssa.liveness" "GC-preserving SSA liveness analysis"
"The " { $vocab-link "compiler.cfg.register-allocation.ssa.liveness" } " vocabulary performs SSA liveness analysis that preserves explicit GC root and derived-pointer base uses across instructions." ;

ABOUT: "compiler.cfg.register-allocation.ssa.liveness"
