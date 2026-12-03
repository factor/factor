USING: help.markup help.syntax ;
IN: cpu.arm.64.features.windows.kernel32

ARTICLE: "cpu.arm.64.features.windows.kernel32" "Windows Kernel32 ARM64 feature detection"
"The " { $vocab-link "cpu.arm.64.features.windows.kernel32" } " vocabulary implements Windows ARM64 processor feature querying via kernel32. It delegates the windows-processor-feature hook to the Win32 IsProcessorFeaturePresent API." ;

ABOUT: "cpu.arm.64.features.windows.kernel32"
