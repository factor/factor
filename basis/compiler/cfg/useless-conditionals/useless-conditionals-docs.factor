USING: help.markup help.syntax ;
IN: compiler.cfg.useless-conditionals

ARTICLE: "compiler.cfg.useless-conditionals" "CFG useless conditional branch elimination"
"The " { $vocab-link "compiler.cfg.useless-conditionals" } " vocabulary eliminates conditional branch instructions whose targets resolve to the same basic block by replacing them with unconditional jumps." ;

ABOUT: "compiler.cfg.useless-conditionals"
