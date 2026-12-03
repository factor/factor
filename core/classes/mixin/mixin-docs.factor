USING: help.markup help.syntax words compiler.units
classes sequences ;
IN: classes.mixin

ARTICLE: "mixins" "Mixin classes"
"An object is an instance of a union class if it is an instance of one of its members. In this respect, mixin classes are identical to union classes. However, mixin classes have the additional property that they are " { $emphasis "open" } "; new classes can be added to the mixin after the original definition of the mixin."
{ $subsections
    POSTPONE: MIXIN:
    POSTPONE: INSTANCE:
    define-mixin-class
    add-mixin-instance
    remove-mixin-instance
    check-types
}
"The set of mixin classes is a class:"
{ $subsections
    mixin-class
    mixin-class?
}
"Mixin instance declarations are represented as definition specifiers:"
{ $subsections
    mixin-instance
    <mixin-instance>
}
"Mixins are used to defines suites of behavior which are generally useful and can be applied to user-defined classes. For example, the " { $link immutable-sequence } " mixin can be used with user-defined sequences to make them immutable."
{ $see-also "unions" "maybes" "tuple-subclassing" } ;

HELP: mixin-class
{ $class-description "The class of mixin classes." } ;

HELP: define-mixin-class
{ $values { "class" word } }
{ $description "Defines a mixin class. This is the run time equivalent of " { $link POSTPONE: MIXIN: } "." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." }
{ $side-effects "class" } ;

HELP: add-mixin-instance
{ $values { "class" class } { "mixin" class } }
{ $description "Defines a class to be an instance of a mixin class. This is the run time equivalent of " { $link POSTPONE: INSTANCE: } "." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." }
{ $side-effects "class" } ;

HELP: remove-mixin-instance
{ $values { "class" class } { "mixin" mixin-class } }
{ $description "Removes " { $snippet "class" } " from " { $snippet "mixin" } " if it is currently an instance, updating dependent classes and methods." }
{ $notes "This word must be called from inside " { $link with-compilation-unit } "." }
{ $side-effects "mixin" } ;

HELP: check-types
{ $values { "class" class } { "mixin" mixin-class } }
{ $description "Checks that " { $snippet "class" } " is an instance of " { $link class } " and " { $snippet "mixin" } " is an instance of " { $link mixin-class } ", leaving both on the stack if valid." }
{ $errors "Throws a " { $link not-an-instance } " error if either argument is not an instance of the expected class." } ;

HELP: mixin-instance
{ $class-description "A definition specifier representing an " { $link POSTPONE: INSTANCE: } " declaration that associates a class with a mixin class. Implementing the definition protocol on " { $link mixin-instance } " ensures that removing an " { $link POSTPONE: INSTANCE: } " declaration from a source file removes the class from the mixin." }
{ $slots
    { "class" { "the " { $link class } " registered as an instance of the mixin" } }
    { "mixin" { "the " { $link mixin-class } " to which the class belongs" } }
} ;

HELP: <mixin-instance>
{ $values { "class" class } { "mixin" mixin-class } { "mixin-instance" mixin-instance } }
{ $description "Constructs a new " { $link mixin-instance } " definition specifier pairing " { $snippet "class" } " with " { $snippet "mixin" } "." } ;

{ mixin-class define-mixin-class add-mixin-instance POSTPONE: MIXIN: POSTPONE: INSTANCE: } related-words

ABOUT: "mixins"
