USING: help.markup help.syntax ;
IN: compiler.cfg.register-allocation.ssa.bases

ARTICLE: "compiler.cfg.register-allocation.ssa.bases" "SSA companion-base provenance for derived pointers"
"The " { $vocab-link "compiler.cfg.register-allocation.ssa.bases" } " vocabulary tracks derived pointer definitions and companion tagged base phis across CFG edges to keep moving garbage collection safe during SSA register allocation." ;

ABOUT: "compiler.cfg.register-allocation.ssa.bases"
