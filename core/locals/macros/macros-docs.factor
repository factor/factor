! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax ;
IN: locals.macros

ARTICLE: "locals.macros" "Macro expansion inside lambdas"
"The " { $vocab-link "locals.macros" } " vocabulary integrates " { $vocab-link "locals" } " with " { $vocab-link "macros.expander" } " by implementing macro expansion and literal protection methods on " { $vocab-link "locals.types" } " forms so that macros can be expanded inside lexical scopes prior to closure rewriting." ;

ABOUT: "locals.macros"
