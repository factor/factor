USING: help.tips help.markup help.syntax ui.operations
tools.walker tools.time ui.tools.operations ;
IN: ui.tools.operations

TIP: "Press " { $operation com-stack-effect } " to print the stack effect of the code in the input field without executing it (" { $link "inference" } ")." ;

TIP: "Press " { $operation walk } " to single-step through the code in the input field (" { $link "ui-walker" } ")." ;

TIP: "Press " { $operation time } " to time execution of the code in the input field (" { $link "timing" } ")." ;

ARTICLE: "ui.tools.operations" "Standard UI presentation operations"
"The " { $vocab-link "ui.tools.operations" } " vocabulary registers standard presentation operations on objects for graphical developer tools, including inspecting, prettyprinting, and listener commands." ;

ABOUT: "ui.tools.operations"
