USING: compiler.cfg compiler.cfg.utilities help.markup help.syntax ;
IN: compiler.cfg.branch-splitting

HELP: clone-basic-block
{ $values { "bb" basic-block } { "bb'" basic-block } }
{ $description "The new block temporarily gets the same RPO number as the old one, until the next time RPO is computed. This is just to make " { $link back-edge? } " work." } ;

ARTICLE: "compiler.cfg.branch-splitting" "CFG branch splitting pass"
"The " { $vocab-link "compiler.cfg.branch-splitting" } " vocabulary implements a compiler CFG pass that clones basic blocks and renames temporaries to split branches."
{ $subsections
    clone-basic-block
} ;

ABOUT: "compiler.cfg.branch-splitting"
