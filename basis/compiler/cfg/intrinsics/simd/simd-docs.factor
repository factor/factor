USING: compiler.cfg.instructions compiler.tree help.markup help.syntax
math.vectors ;
IN: compiler.cfg.intrinsics.simd

HELP: emit-simd-v+
{ $values { "node" node } }
{ $description "Emits instructions for SIMD vector addition." }
{ $see-also ##add-vector v+ } ;

ARTICLE: "compiler.cfg.intrinsics.simd" "CFG intrinsics for SIMD vector operations"
"The " { $vocab-link "compiler.cfg.intrinsics.simd" } " vocabulary generates CFG instructions for SIMD vector operations and compound vector primitives."
{ $subsections
    emit-simd-v+
} ;

ABOUT: "compiler.cfg.intrinsics.simd"
