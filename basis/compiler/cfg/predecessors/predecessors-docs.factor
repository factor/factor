USING: compiler.cfg help.markup help.syntax kernel ;
IN: compiler.cfg.predecessors

HELP: needs-predecessors
{ $values { "cfg" cfg } }
{ $description "Computes predecessor info for the cfg unless it already is up-to-date." } ;

ARTICLE: "compiler.cfg.predecessors" "CFG basic block predecessor computation"
"The " { $vocab-link "compiler.cfg.predecessors" } " vocabulary computes basic block predecessor lists and prunes stale phi node inputs in the compiler CFG."
{ $subsections
    needs-predecessors
} ;

ABOUT: "compiler.cfg.predecessors"
