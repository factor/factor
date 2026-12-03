USING: help.markup help.syntax ;
IN: compiler.cfg.register-allocation.verifier

ARTICLE: "compiler.cfg.register-allocation.verifier" "Symbolic register-allocation value-flow verifier"
"The " { $vocab-link "compiler.cfg.register-allocation.verifier" } " vocabulary performs independent symbolic verification of final register-allocation value flow, edges, rematerialization, and GC roots against the original SSA." ;

ABOUT: "compiler.cfg.register-allocation.verifier"
