USING: byte-vectors checksums.common kernel sequences tools.test ;

{ 55 } [ 0 calculate-pad-length ] unit-test
{ 0 } [ 55 calculate-pad-length ] unit-test
{ 63 } [ 56 calculate-pad-length ] unit-test
{ 56 } [ 63 calculate-pad-length ] unit-test

{ 111 } [ 0 calculate-pad-length-128 ] unit-test
{ 0 } [ 111 calculate-pad-length-128 ] unit-test
{ 127 } [ 112 calculate-pad-length-128 ] unit-test
{ 112 } [ 127 calculate-pad-length-128 ] unit-test

{ 1 } [ BV{ } clone t 0 pad-last-block length ] unit-test
{ 1 } [ 55 <byte-vector> t 55 pad-last-block length ] unit-test
{ 2 } [ 56 <byte-vector> t 56 pad-last-block length ] unit-test
{ 1 } [ BV{ } clone t 0 pad-last-block-128 length ] unit-test
{ 1 } [ 111 <byte-vector> t 111 pad-last-block-128 length ] unit-test
{ 2 } [ 112 <byte-vector> t 112 pad-last-block-128 length ] unit-test
