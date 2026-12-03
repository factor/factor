IN: ui.pens.gradient
USING: help.markup help.syntax ui.pens colors ;

HELP: gradient
{ $class-description "A class implementing the " { $link draw-interior } " generic word to draw a smoothly shaded transition between colors. The " { $snippet "colors" } " slot stores a sequence of " { $link color } " instances, and the gradient is drawn in the direction given by the " { $snippet "orientation" } " slot of the gadget." }
{ $notes "See " { $link "colors" } "." } ;

ARTICLE: "ui.pens.gradient" "Gradient-filled UI pen implementation"
"The " { $vocab-link "ui.pens.gradient" } " vocabulary implements caching UI pens that render multi-color gradients using vertex and color arrays."
{ $subsections
    gradient
} ;

ABOUT: "ui.pens.gradient"
