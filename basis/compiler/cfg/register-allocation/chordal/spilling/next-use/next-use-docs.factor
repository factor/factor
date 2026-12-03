USING: help.markup help.syntax ;
IN: compiler.cfg.register-allocation.chordal.spilling.next-use

ARTICLE: "compiler.cfg.register-allocation.chordal.spilling.next-use" "Next-use distance analysis for chordal spilling"
"The " { $vocab-link "compiler.cfg.register-allocation.chordal.spilling.next-use" } " vocabulary computes instruction-count next-use distances, including loop-exit penalties and GC map uses, for chordal SSA spilling." ;

ABOUT: "compiler.cfg.register-allocation.chordal.spilling.next-use"
