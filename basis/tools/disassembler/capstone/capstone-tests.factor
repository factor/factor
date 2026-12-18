USING: alien.data destructors kernel libc sequences system
tools.disassembler.capstone.private tools.test ;
IN: tools.disassembler.capstone.tests

cpu arm.64? [
    ! B +12, eight bytes of inline data, RET.
    { "c0035fd6" } [
        [
            B{ 3 0 0 20 255 255 255 255 255 255 255 255 192 3 95 214 }
            [ malloc-byte-array &free ] [ length ] bi
            0 make-disassembly last second
        ] with-destructors
    ] unit-test
] when
