USING: help.markup help.syntax ;
IN: compiler.cfg.register-allocation.rematerialization

ARTICLE: "compiler.cfg.register-allocation.rematerialization" "Shared cheap constant rematerialization"
"The " { $vocab-link "compiler.cfg.register-allocation.rematerialization" } " vocabulary provides conservative rematerialization recipes for cheap constants (small integers, small tagged fixnums, " { $link f } ", and zero/filled SIMD vectors) shared across CFG register allocators." ;

ABOUT: "compiler.cfg.register-allocation.rematerialization"
