USING: compiler.cfg.instructions help.markup help.syntax kernel ;
IN: compiler.cfg.value-numbering.math

HELP: diagonal?
{ $values { "insn" insn } { "?" boolean } }
{ $description "Whether the two inputs to the 'insn' performing a binary operation has the same value number or not." } ;

ARTICLE: "compiler.cfg.value-numbering.math" "Value numbering arithmetic and tag rewrites"
"The " { $vocab-link "compiler.cfg.value-numbering.math" } " vocabulary defines algebraic, arithmetic, and tag-conversion rewrite rules for the CFG global value numbering pass."
{ $subsections
    diagonal?
} ;

ABOUT: "compiler.cfg.value-numbering.math"
