USING: help.markup help.syntax ;
IN: cpu.riscv.64.abi

ARTICLE: "cpu.riscv.64.abi" "C ABI for 64-bit RISC-V"
"The " { $vocab-link "cpu.riscv.64.abi" } " vocabulary implements 64-bit RISC-V C ABI support for the compiler backend. It computes flattened ABI member descriptors with byte offsets, widths, and representations for C types and arrays." ;

ABOUT: "cpu.riscv.64.abi"
