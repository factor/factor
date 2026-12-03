USING: compiler.cfg compiler.tree help.markup help.syntax kernel
kernel.private ;
IN: compiler.cfg.intrinsics.misc

HELP: emit-context-object
{ $values
  { "block" "current " { $link basic-block } }
  { "node" node }
  { "block'" basic-block }
}
{ $description "Emits intrinsic code for a call to the " { $link context-object } " primitive." } ;

HELP: emit-eq
{ $values { "node" node } }
{ $description "Intrinsic emitter for the " { $link eq? } " word." } ;

ARTICLE: "compiler.cfg.intrinsics.misc" "CFG intrinsics for miscellaneous primitives"
"The " { $vocab-link "compiler.cfg.intrinsics.misc" } " vocabulary generates CFG instructions for miscellaneous primitive operations such as tag extraction, equality checks, and VM special or context object access."
{ $subsections
    emit-context-object
    emit-eq
} ;

ABOUT: "compiler.cfg.intrinsics.misc"
