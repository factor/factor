USING: fry io.encodings.string io.encodings.utf8 kernel math
math.order random sequences strings ;
IN: benchmark.utf8

: utf8-benchmark ( -- )
    100,000 0xffff randoms
    [ dup 0xd800 0xdfff between? [ drop 0xfffd ] when ] "" map-as
    1,000 swap '[ _ dup utf8 encode utf8 decode assert= ] times ;

MAIN: utf8-benchmark
