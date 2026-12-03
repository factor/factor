USING: help.markup help.syntax ;
IN: compiler.cfg.multiply-negate

ARTICLE: "compiler.cfg.multiply-negate" "Multiply-negate CFG instruction fusion"
"The " { $vocab-link "compiler.cfg.multiply-negate" } " vocabulary fuses single-use integer multiplication instructions followed by negation into combined multiply-negate instructions in SSA-form CFGs." ;

ABOUT: "compiler.cfg.multiply-negate"
