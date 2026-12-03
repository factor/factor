USING: generic.standard help.markup help.syntax words ;
IN: generic.hook

ARTICLE: "generic.hook" "Hook method combination"
"The " { $vocab-link "generic.hook" } " vocabulary implements the hook method combination, which dispatches on the value of a dynamically-scoped variable rather than a stack element. See " { $link POSTPONE: HOOK: } "."
{ $subsections
    hook-combination
    <hook-combination>
    hook-generic
} ;

ABOUT: "generic.hook"

HELP: hook-combination
{ $class-description
    "Performs hook method combination. See " { $link POSTPONE: HOOK: } "."
}
{ $slots
    { "var" "the variable symbol whose value is dispatched on" }
} ;

HELP: <hook-combination>
{ $values { "var" word } { "hook-combination" hook-combination } }
{ $description "Constructs a " { $link hook-combination } " that dispatches on the value of the dynamic variable " { $snippet "var" } "." } ;

HELP: hook-generic
{ $class-description "The class of generic words using " { $link hook-combination } ", defined with " { $link POSTPONE: HOOK: } "." } ;

{ standard-combination hook-combination } related-words
