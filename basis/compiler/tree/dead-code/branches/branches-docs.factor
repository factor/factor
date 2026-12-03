USING: help.markup help.syntax ;
IN: compiler.tree.dead-code.branches

ARTICLE: "compiler.tree.dead-code.branches" "Tree IR dead branch elimination"
"The " { $vocab-link "compiler.tree.dead-code.branches" } " vocabulary implements liveness propagation and dead code removal for conditional branches and phi nodes in compiler tree IR." ;

ABOUT: "compiler.tree.dead-code.branches"
