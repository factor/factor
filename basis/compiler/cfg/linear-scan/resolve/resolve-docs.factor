USING: help.markup help.syntax ;
IN: compiler.cfg.linear-scan.resolve

HELP: location
{ $class-description "Represents an abstract location such as a cpu register or a spill slot." } ;

ARTICLE: "compiler.cfg.linear-scan.resolve" "Linear-scan register allocation control-flow resolution"
"The " { $vocab-link "compiler.cfg.linear-scan.resolve" } " vocabulary resolves register and spill-slot location differences across control-flow edges during linear-scan register allocation."
{ $subsections
    location
} ;

ABOUT: "compiler.cfg.linear-scan.resolve"
