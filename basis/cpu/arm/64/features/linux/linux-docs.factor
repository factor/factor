USING: help.markup help.syntax ;
IN: cpu.arm.64.features.linux

ARTICLE: "cpu.arm.64.features.linux" "Linux ARM64 CPU feature detection"
"The " { $vocab-link "cpu.arm.64.features.linux" } " vocabulary implements runtime ARM64 CPU feature detection on Linux. It queries hardware capability flags via libc getauxval to detect dotprod, fp16, bf16, and i8mm support." ;

ABOUT: "cpu.arm.64.features.linux"
