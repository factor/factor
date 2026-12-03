USING: help.markup help.syntax ;
IN: compiler.tree.modular-arithmetic

ARTICLE: "compiler.tree.modular-arithmetic" "Tree IR modular arithmetic optimization"
"The " { $vocab-link "compiler.tree.modular-arithmetic" } " vocabulary implements a late-stage optimization pass that narrows integer operations when only low-order bits are used." ;

ABOUT: "compiler.tree.modular-arithmetic"
