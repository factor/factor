! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: classes classes.tuple compiler.units help.markup help.syntax
kernel sequences words ;
IN: classes.error

ARTICLE: "classes.error" "Error classes"
"The " { $vocab-link "classes.error" } " vocabulary implements error tuple classes defined with " { $link POSTPONE: ERROR: } ". An error class is a " { $link tuple-class } " whose slots are all read-only and whose class word also serves as a constructor that instantiates and throws the error."
$nl
"Error classes and error tuple instances form classes:"
{ $subsections
    error-class
    error-class?
    error-tuple
    error-tuple?
}
"Defining an error class at run time:"
{ $subsections define-error-class } ;

ABOUT: "classes.error"

HELP: error-class
{ $class-description "The class of error tuple class words defined with " { $link POSTPONE: ERROR: } " or " { $link define-error-class } "." } ;

HELP: error-tuple
{ $class-description "The class of tuple instances whose class is an " { $link error-class } "." } ;

HELP: define-error-class
{ $values { "class" word } { "superclass" class } { "slots" sequence } }
{ $description "Defines an error tuple class inheriting from " { $snippet "superclass" } " with read-only " { $snippet "slots" } ", and defines " { $snippet "class" } " as a word that constructs an instance with " { $link boa } " and throws it with " { $link throw } ". This is the run-time equivalent of " { $link POSTPONE: ERROR: } "." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." }
{ $side-effects "class" } ;
