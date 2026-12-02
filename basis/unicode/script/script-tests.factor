USING: tools.test unicode unicode.data ;

{ "Latin" } [ CHAR: a script-of ] unit-test
{ "Common" } [ 0 script-of ] unit-test
{ "Unknown" } [ 0x0378 script-of ] unit-test
{ "Unknown" } [ 0xE000 script-of ] unit-test
{ "Unknown" } [ -1 script-of ] unit-test
{ "Unknown" } [ 0x110000 script-of ] unit-test

! Category table, Plane 3/14/15/16, bignum safety, simple-title, combine-chars, names
{ "Cf" } [ 0xE0001 category ] unit-test
{ "Cn" } [ 0xE0002 category ] unit-test
{ "Mn" } [ 0xE0100 category ] unit-test
{ "Lo" } [ 0x30000 category ] unit-test
{ "Lo" } [ 0x3D000 category ] unit-test
{ "Co" } [ 0xF0000 category ] unit-test
{ "Cn" } [ 0xFFFFE category ] unit-test
{ "Cn" } [ -1 category ] unit-test
{ "Cn" } [ 0x110000 category ] unit-test
{ f } [ -1 character? ] unit-test
{ f } [ 0x110000 character? ] unit-test
{ f } [ 1000000000000000000000000000000000000000 Letter? ] unit-test
{ 0x01C5 } [ 0x01C5 ch>title ] unit-test
{ 0x01C5 } [ 0x01C6 ch>title ] unit-test
{ 0x10D0 } [ 0x10D0 ch>title ] unit-test
{ f } [ 0x0308 0x0301 combine-chars ] unit-test
{ 0 } [ CHAR: a combining-class ] unit-test
{ "cjk-unified-ideograph-4e00" } [ 0x4E00 char>name ] unit-test
{ 0x4E00 } [ "CJK UNIFIED IDEOGRAPH-4E00" name>char ] unit-test
{ "hangul-syllable-ga" } [ 0xAC00 char>name ] unit-test
{ 0xAC00 } [ "HANGUL SYLLABLE GA" name>char ] unit-test
{ f } [ "<control>" name>char ] unit-test
