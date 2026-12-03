USING: assocs compiler.cfg help.markup help.syntax ;
IN: compiler.cfg.stacks.padding

HELP: initial-state
{ $description "Initially the stack bottom is at 0 for both the data and retain stacks and no replaces have been registered." } ;

HELP: trace-stack-state
{ $values { "cfg" cfg } { "assoc" assoc } }
{ $description "Outputs an assoc with the instruction numbers as keys and as values two tuples of the data and retain stacks shapes before that instruction. All instructions in the cfg gets numbered as a side-effect." } ;

ARTICLE: "compiler.cfg.stacks.padding" "CFG stack slot initialization analysis"
"The " { $vocab-link "compiler.cfg.stacks.padding" } " vocabulary analyzes stack slot initialization states across the CFG to support stack clearing and padding."
{ $subsections
    initial-state
    trace-stack-state
} ;

ABOUT: "compiler.cfg.stacks.padding"
