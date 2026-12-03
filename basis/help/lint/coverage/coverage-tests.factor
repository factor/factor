! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: accessors help.lint.coverage kernel sequences tools.test ;
IN: help.lint.coverage.tests

{ t } [ "help.lint.coverage" vocab-coverage coverage-complete? ] unit-test
{ t } [ "help.lint.coverage" undocumented-words empty? ] unit-test
{ t } [ "help.lint.coverage" vocab-coverage summary?>> ] unit-test
{ t } [ "help.lint.coverage" vocab-coverage about?>> ] unit-test
