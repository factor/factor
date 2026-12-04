USING: help.markup help.syntax math ;
IN: gpu.util.wasd

HELP: wasd-world
{ $class-description "A wasd-world is a 3d world in which the camera can move using the keybindings 'w', 'a', 's' and 'd' and the view can rotate using the camera." } ;

HELP: wasd-near-plane
{ $values
  { "world" wasd-world }
  { "near-plane" float }
} { $description "Near plane of the 3d world." } ;

ARTICLE: "gpu.util.wasd" "First-person camera scene scaffolding"
"The " { $vocab-link "gpu.util.wasd" } " vocabulary provides scaffolding for GPU demo worlds explored with first-person WASD controls. It defines a game world subclass tracking camera position and orientation alongside configurable near plane, far plane, speed, and mouse scaling generics." ;

ABOUT: "gpu.util.wasd"
