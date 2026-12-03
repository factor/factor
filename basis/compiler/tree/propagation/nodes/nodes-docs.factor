USING: assocs compiler.tree help.markup help.syntax sequences ;
IN: compiler.tree.propagation.nodes

HELP: annotate-node
{ $values { "node" node } }
{ $description "Initializes the info slot for SSA tree nodes that have it." } ;

HELP: extract-value-info
{ $values { "values" sequence } { "assoc" assoc } }
{ $description "Creates an assoc mapping values to infos for the 'values'." } ;

HELP: propagate-around
{ $values { "node" node } }
{ $description "Performs value propagation for an SSA node." } ;

ARTICLE: "compiler.tree.propagation.nodes" "Tree IR propagation node dispatch"
"The " { $vocab-link "compiler.tree.propagation.nodes" } " vocabulary defines generic node dispatch hooks and value-info annotation helpers for the tree IR type propagation pass."
{ $subsections
    annotate-node
    extract-value-info
    propagate-around
} ;

ABOUT: "compiler.tree.propagation.nodes"
