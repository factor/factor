USING: help.markup help.syntax math vm ;
IN: cpu.x86.64

HELP: vm-reg
{ $values { "reg" "a register symbol" } }
{ $description
  "Symbol of the machine register that holds the address of the virtual machine."
}
{ $see-also vm } ;

HELP: param-reg
{ $values { "n" number } { "reg" "a register symbol" } }
{ $description "Symbol of the machine register for the nth function parameter (0-based)." } ;

ARTICLE: "cpu.x86.64" "Compiler backend for 64-bit x86"
"The " { $vocab-link "cpu.x86.64" } " vocabulary implements the 64-bit x86 compiler backend extending the 32-bit x86 backend. It defines register assignments such as parameter, return, stack, frame, and machine registers for x86.64." ;

ABOUT: "cpu.x86.64"
