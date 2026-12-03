USING: classes classes.algebra.private classes.private help.markup
help.syntax kernel math math.order sequences ;
IN: classes.algebra

ARTICLE: "classes.algebra" "Class algebra"
"The " { $vocab-link "classes.algebra" } " vocabulary implements set-theoretic operations and linearization over Factor's class partial order."
{ $subsections
    "class-operations"
    "class-linearization"
} ;

ABOUT: "classes.algebra"

ARTICLE: "class-operations" "Class operations"
"Set-theoretic operations on classes:"
{ $subsections
    class=
    class<
    class<=
    class-not
    class-and
    class-or
    classes-intersect?
    compare-classes
    +incomparable+
    evaluate-class-predicate
    only-classoid?
    flatten-class
} ;

ARTICLE: "class-linearization" "Class linearization"
"Classes have an intrinsic partial order; given two classes A and B, we either have that A is a subset of B, B is a subset of A, A and B are equal as sets, or they are incomparable. The last two situations present difficulties for method dispatch:"
{ $list
    "If a generic word defines a method on a mixin class A and another on class B, and B is the only instance of A, there is an ambiguity because A and B are equal as sets; any object that is an instance of one is an instance of both."
    { "If a generic word defines methods on two union classes which are incomparable but not disjoint, for example " { $link sequence } " and " { $link number } ", there is an ambiguity because the generic word may be called on an object that is an instance of both unions." }
}
"The first ambiguity is resolved with a tie-breaker that compares metaclasses. The intrinsic meta-class order, from most-specific to least-specific:"
{ $list
    "Built-in classes and tuple classes"
    "Predicate classes"
    "Union classes"
    "Mixin classes"
}
"This means that in the above example, the generic word with methods on a mixin and its sole instance will always call the method for the sole instance, since it is more specific than a mixin class."
$nl
"The second problem is resolved with another tie-breaker. When performing the topological sort of classes, if there are multiple candidates at any given step of the sort, lexicographical order on the class name is used."
$nl
"Operations:"
{ $subsections
    class<
    largest-class
    sort-classes
    smallest-class
    topological-sort-failed
}
"Metaclass order:"
{ $subsections rank-class } ;

HELP: flatten-class
{ $values { "class" class } { "seq" { $sequence class } } }
{ $description "Outputs a set of builtin and tuple classes whose union is the smallest cover of " { $snippet "class" } "." } ;

HELP: class<=
{ $values { "first" class } { "second" class } { "?" boolean } }
{ $description "Tests if all instances of " { $snippet "class1" } " are also instances of " { $snippet "class2" } "." }
{ $notes "Classes are partially ordered. This means that if " { $snippet "class1 <= class2" } " and " { $snippet "class2 <= class1" } ", then " { $snippet "class1 <= class2" } ". Also, if " { $snippet "class1 <= class2" } " and " { $snippet "class2 <= class3" } ", then " { $snippet "class1 <= class3" } "." } ;

HELP: class-and
{ $values { "first" class } { "second" class } { "class" class } }
{ $description "Outputs the largest anonymous class contained in both " { $snippet "class1" } " and " { $snippet "class2" } "." } ;

HELP: class-not
{ $values { "class" class } { "complement" class } }
{ $description "Outputs the complement class of 'class'." } ;

HELP: class-or
{ $values { "first" class } { "second" class } { "class" class } }
{ $description "Outputs the smallest anonymous class containing both " { $snippet "class1" } " and " { $snippet "class2" } "." } ;

HELP: classes-intersect?
{ $values { "first" class } { "second" class } { "?" boolean } }
{ $description "Tests if two classes have a non-empty intersection. If the intersection is empty, no object can be an instance of both classes at once." } ;

HELP: normalize-class
{ $values { "class" class } { "class'" class } }
{ $description "Normalizes a class in such a way that it becomes easier to perform algebra on it." } ;

HELP: smallest-class
{ $values { "classes" "a sequence of class words" } { "class/f" { $maybe class } } }
{ $description "Outputs a minimum class from the given sequence." } ;

HELP: sort-classes
{ $values { "seq" { $sequence class } } { "newseq" { $sequence class } } }
{ $description "Outputs a linear sort of a sequence of classes. Larger classes come before their subclasses." } ;

HELP: +incomparable+
{ $description "Output by " { $link compare-classes } " and " { $link evaluate-class-predicate } " when neither class is a subclass of the other." } ;

HELP: class<
{ $values { "first" classoid } { "second" classoid } { "?" boolean } }
{ $description "Tests if " { $snippet "first" } " is strictly more specific than " { $snippet "second" } ". Outputs " { $link t } " if " { $snippet "first" } " is a strict subset of " { $snippet "second" } ", or if they are equal as sets and " { $snippet "first" } " has a lower metaclass rank via " { $link rank-class } "." } ;

HELP: class=
{ $values { "first" classoid } { "second" classoid } { "?" boolean } }
{ $description "Tests if " { $snippet "first" } " and " { $snippet "second" } " contain the exact same set of instances." } ;

HELP: compare-classes
{ $values { "first" classoid } { "second" classoid } { "<=>" "one of " { $link +lt+ } ", " { $link +eq+ } ", " { $link +gt+ } ", or " { $link +incomparable+ } } }
{ $description "Compares " { $snippet "first" } " and " { $snippet "second" } " under the subset partial order " { $link class<= } ". Outputs " { $link +eq+ } " if they are equal, " { $link +lt+ } " if " { $snippet "first" } " is a strict subset of " { $snippet "second" } ", " { $link +gt+ } " if " { $snippet "second" } " is a strict subset of " { $snippet "first" } ", and " { $link +incomparable+ } " if neither is a subset of the other." } ;

HELP: evaluate-class-predicate
{ $values { "class1" classoid } { "class2" classoid } { "?" "a boolean or " { $link +incomparable+ } } }
{ $description "Statically evaluates testing an instance of " { $snippet "class1" } " for membership in " { $snippet "class2" } ". Outputs " { $link t } " if " { $snippet "class1" } " is a subclass of " { $snippet "class2" } ", " { $link f } " if they are disjoint, and " { $link +incomparable+ } " otherwise." } ;

HELP: only-classoid?
{ $values { "obj" object } { "?" boolean } }
{ $description "Outputs " { $link t } " if " { $snippet "obj" } " is an anonymous " { $link classoid } " (not a named " { $link class } " word), and " { $link f } " otherwise." } ;

HELP: largest-class
{ $values { "seq" { $sequence classoid } } { "n" integer } { "elt" classoid } }
{ $description "Finds the last maximal element in " { $snippet "seq" } " with respect to " { $link class< } ", outputting its index " { $snippet "n" } " and the class " { $snippet "elt" } "." }
{ $errors "Throws a " { $link topological-sort-failed } " error if no maximal class exists in " { $snippet "seq" } "." } ;

HELP: topological-sort-failed
{ $error-description "Thrown by " { $link largest-class } " and " { $link sort-classes } " when a sequence of classes cannot be topologically sorted because the " { $link class< } " ordering contains a cycle." } ;
