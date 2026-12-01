USING: accessors alien alien.accessors byte-arrays compiler.cfg
compiler.cfg.builder.blocks compiler.cfg.instructions
compiler.cfg.intrinsics.alien compiler.test compiler.tree
compiler.tree.propagation.info cpu.architecture kernel kernel.private
make math math.intervals sequences tools.test ;
IN: compiler.cfg.intrinsics.alien.tests

! emit-<displaced-alien>

: call-<displaced-alien> ( -- #call )
    T{ #call
       { word <displaced-alien> }
       { in-d V{ 8583268 8583269 } }
       { out-d { 8583267 } }
       { info
         H{
             {
                 8583267
                 T{ value-info-state
                    { class object }
                    { interval full-interval }
                 }
             }
             {
                 8583268
                 T{ value-info-state
                    { class object }
                    { interval full-interval }
                 }
             }
             {
                 8583269
                 T{ value-info-state
                    { class object }
                    { interval full-interval }
                 }
             }
         }
       }
    } ;

{
    V{
        T{ ##call { word <displaced-alien> } }
        T{ ##branch }
    }
} [
    <basic-block> dup set-basic-block
    call-<displaced-alien> emit-<displaced-alien>
    predecessors>> first instructions>>
] cfg-unit-test

! emit-alien-cell
{
    V{
        T{ ##load-integer { dst 3 } { val 0 } }
        T{ ##add { dst 4 } { src1 3 } { src2 2 } }
        T{ ##load-memory-imm
           { dst 5 }
           { base 4 }
           { offset 0 }
           { rep int-rep }
        }
        T{ ##box-alien { dst 7 } { src 5 } { temp 6 } }
    }
} [
    <basic-block>
    T{ #call
       { word alien-cell }
       { in-d V{ 10 20 } }
       { out-d { 30 } }
    } [ emit-alien-cell drop ] V{ } make
] cfg-unit-test

! Regression: 64-bit alien-signed-8 / alien-unsigned-8 must not lose top tag-bits
{
    {
        0
        -1
        -9223372036854775808
        9223372036854775807
        4612811918334230528
    }
} [
    {
        0
        -1
        -9223372036854775808
        9223372036854775807
        4612811918334230528
    } [
        8 <byte-array> [ 0 set-alien-signed-8 ] keep
        0 [ { byte-array fixnum } declare alien-signed-8 ] compile-call
    ] map
] unit-test

{
    {
        0
        1
        4612811918334230528
        9223372036854775808
        18446744073709551615
    }
} [
    {
        0
        1
        4612811918334230528
        9223372036854775808
        18446744073709551615
    } [
        8 <byte-array> [ 0 set-alien-unsigned-8 ] keep
        0 [ { byte-array fixnum } declare alien-unsigned-8 ] compile-call
    ] map
] unit-test
