USING: help.markup help.syntax ;
IN: compiler.cfg.tco

ARTICLE: "compiler.cfg.tco" "CFG tail call optimization"
"The " { $vocab-link "compiler.cfg.tco" } " vocabulary detects tail calls in CFG basic blocks and converts eligible calls followed by returns into tail calls." ;

ABOUT: "compiler.cfg.tco"
