USING: accessors alien.c-types alien.data classes.struct kernel
math math.floats.half math.order sequences specialized-arrays
tools.test ;
SPECIALIZED-ARRAY: half
IN: math.floats.half.tests

{ 0x0000 } [  0.0  half>bits ] unit-test
{ 0x8000 } [ -0.0  half>bits ] unit-test
{ 0x3e00 } [  1.5  half>bits ] unit-test
{ 0xbe00 } [ -1.5  half>bits ] unit-test
{ 0x7c00 } [  1/0. half>bits ] unit-test
{ 0xfc00 } [ -1/0. half>bits ] unit-test
{ 0x7eaa } [ NAN: aaaaaaaaaaaaa half>bits ] unit-test

! too-big floats overflow to infinity
{ 0x7c00 } [   65536.0 half>bits ] unit-test
{ 0xfc00 } [  -65536.0 half>bits ] unit-test
{ 0x7c00 } [  131072.0 half>bits ] unit-test
{ 0xfc00 } [ -131072.0 half>bits ] unit-test

! too-small floats flush to zero
{ 0x0000 } [  1.0e-9 half>bits ] unit-test
{ 0x8000 } [ -1.0e-9 half>bits ] unit-test

{  0.0  } [ 0x0000 bits>half ] unit-test
{ -0.0  } [ 0x8000 bits>half ] unit-test
{  1.5  } [ 0x3e00 bits>half ] unit-test
{ -1.5  } [ 0xbe00 bits>half ] unit-test
{  1/0. } [ 0x7c00 bits>half ] unit-test
{ -1/0. } [ 0xfc00 bits>half ] unit-test
{  3.0  } [ 0x4200 bits>half ] unit-test
{    t  } [ 0x7e00 bits>half fp-nan? ] unit-test

STRUCT: halves
    { tom half }
    { dick half }
    { harry half }
    { harry-jr half } ;

{ 8 } [ halves heap-size ] unit-test

{ 3.0 } [
    halves new
        3.0 >>dick
    dick>>
] unit-test

{ half-array{ 1.0 2.0 3.0 1/0. -1/0. } }
[ { 1.0 2.0 3.0 1/0. -1/0. } half >c-array ] unit-test

{ 0x1.0p-24 } [ 1 bits>half ] unit-test

{ t } [
    65536 <iota>
    [ 0x7c01 0x7dff between? ] reject
    [ 0xfc01 0xfdff between? ] reject
    [ dup bits>half half>bits = ] all?
] unit-test

! IEEE 754 round-to-nearest-even on f16 subnormal halfway ties (even & odd)
{
    0x0000 0x0002 0x0004 0x0006 0x000c 0x0010
    0x8000 0x8002 0x8004 0x8006
} [
    0.0000000298023223876953125 half>bits
    0.0000001490116119384765625 half>bits
    0.0000002682209014892578125 half>bits
    0.0000003874301910400390625 half>bits
    0.0000007450580596923828125 half>bits
    0.0000009834766387939453125 half>bits
    -0.0000000298023223876953125 half>bits
    -0.0000001490116119384765625 half>bits
    -0.0000002682209014892578125 half>bits
    -0.0000003874301910400390625 half>bits
] unit-test

{ 0x0002 0x0004 0x0006 0x8002 0x0400 } [
    0.0000000894069671630859375 half>bits
    0.0000002086162567138671875 half>bits
    0.0000003278255462646484375 half>bits
    -0.0000000894069671630859375 half>bits
    0x1.ffc0000000000p-15 half>bits
] unit-test

! Normal ties, overflow boundary, no binary32 double-rounding, and low-payload NaN
{ 0x3c00 0x3c02 0x7bff 0x7c00 0x0001 0x7e00 } [
    1.00048828125 half>bits
    1.00146484375 half>bits
    65519.999 half>bits
    65520.0 half>bits
    0x1.0000000000001p-25 half>bits
    0x7ff0000000000001 bits>double half>bits
] unit-test
