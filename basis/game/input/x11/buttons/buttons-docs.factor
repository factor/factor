USING: help.markup help.syntax math sequences ;
IN: game.input.x11.buttons

HELP: button-mask>buttons
{ $values { "mask" integer } { "buttons" sequence } }
{ $description "Converts an X11 pointer state mask to five booleans in X11 button order. Keyboard modifier bits are ignored." } ;

ARTICLE: "game.input.x11.buttons" "X11 game input button decoding"
"The " { $vocab-link "game.input.x11.buttons" } " vocabulary decodes X11 button bitmasks into button state sequences for the game input subsystem."
{ $subsections
    button-mask>buttons
} ;

ABOUT: "game.input.x11.buttons"
