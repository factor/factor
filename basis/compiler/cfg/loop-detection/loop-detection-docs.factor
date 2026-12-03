USING: compiler.cfg help.markup help.syntax ;
IN: compiler.cfg.loop-detection

HELP: needs-loops
{ $values { "cfg" cfg } }
{ $description "Runs loop detection for the cfg if it isn't valid." } ;

ARTICLE: "compiler.cfg.loop-detection" "CFG natural loop detection"
"The " { $vocab-link "compiler.cfg.loop-detection" } " vocabulary identifies natural loops and their headers and back-edges in the compiler CFG IR."
{ $subsections
    needs-loops
} ;

ABOUT: "compiler.cfg.loop-detection"
