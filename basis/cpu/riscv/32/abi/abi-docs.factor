USING: help.markup help.syntax ;
IN: cpu.riscv.32.abi

ARTICLE: "cpu.riscv.32.abi" "C ABI for 32-bit RISC-V"
"The " { $vocab-link "cpu.riscv.32.abi" } " vocabulary implements 32-bit RISC-V C ABI support for the compiler backend. It flattens C types and arrays into register-eligible members with byte offsets, sizes, and representations." ;

ABOUT: "cpu.riscv.32.abi"
