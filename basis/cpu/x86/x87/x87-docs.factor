USING: help.markup help.syntax ;
IN: cpu.x86.x87

ARTICLE: "cpu.x86.x87" "Floating-point x87 support for x86"
"The " { $vocab-link "cpu.x86.x87" } " vocabulary implements x87 FPU floating-point fallback support for the x86 compiler backend when SSE2 is unavailable. It defines register and memory load, store, and copy operations using x87 instructions." ;

ABOUT: "cpu.x86.x87"
