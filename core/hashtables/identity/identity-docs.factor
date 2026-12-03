! Copyright (C) 2010 Joe Groff.
! See https://factorcode.org/license.txt for BSD license.
USING: assocs hashtables.wrapped help.markup help.syntax kernel ;
IN: hashtables.identity

ARTICLE: "hashtables.identity" "Identity hashtables"
"The " { $vocab-link "hashtables.identity" } " vocabulary implements hashtables that compare keys by object identity (" { $link eq? } " and " { $link identity-hashcode } ") rather than value equality."
$nl
"Identity hashtables form a class:"
{ $subsections
    identity-hashtable
    identity-hashtable?
}
"Constructing identity hashtables:"
{ $subsections
    <identity-hashtable>
    >identity-hashtable
    identity-associate
} ;

ABOUT: "hashtables.identity"

HELP: identity-hashtable
{ $class-description "The class of " { $link wrapped-hashtable } "s that compare keys by object identity (" { $link eq? } ") and hash them with " { $link identity-hashcode } "." } ;

HELP: <identity-hashtable>
{ $values { "n" "a positive integer specifying initial capacity" } { "ihashtable" identity-hashtable } }
{ $description "Creates a new identity hashtable capable of storing " { $snippet "n" } " key/value pairs before growing." } ;

HELP: >identity-hashtable
{ $values { "assoc" assoc } { "ihashtable" identity-hashtable } }
{ $description "Constructs a new identity hashtable from an assoc." } ;

HELP: identity-associate
{ $values { "value" object } { "key" object } { "ihashtable" identity-hashtable } }
{ $description "Creates a new identity hashtable holding a single key/value pair." } ;
