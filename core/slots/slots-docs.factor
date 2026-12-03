USING: alien arrays assocs byte-arrays classes classes.builtin
classes.tuple generic.standard help.markup help.syntax kernel math
quotations sequences slots.private strings words ;
IN: slots

ARTICLE: "accessors" "Slot accessors"
"For every tuple slot, a " { $emphasis "reader" } " method is defined in the " { $vocab-link "accessors" } " vocabulary. The reader is named " { $snippet "slot>>" } " and given a tuple, pushes the slot value on the stack."
$nl
"Writable slots —- that is, those not attributed " { $link read-only } " —- also have a " { $emphasis "writer" } ". The writer is named " { $snippet "slot<<" } " and stores a value into a slot. It has stack effect " { $snippet "( value object -- )" } ". If the slot is specialized to a specific class, the writer checks that the value being written into the slot is an instance of that class first. See " { $link "tuple-declarations" } " for details."
$nl
"In addition, two utility words are defined for each writable slot."
$nl
"The " { $emphasis "setter" } " is named " { $snippet ">>slot" } " and stores a value into a slot. It has stack effect " { $snippet "( object value -- object )" } "."
$nl
"The " { $emphasis "changer" } " is named " { $snippet "change-slot" } ". It applies a quotation to the current slot value and stores the result back in the slot; it has stack effect " { $snippet "( object quot -- object )" } "."
$nl
"Since the reader and writer are generic, words can be written which do not depend on the specific class of tuple passed in, but instead work on any tuple that defines slots with certain names."
$nl
"In most cases, using the setter is preferred over the writer because the stack effect is better suited to the common case where the tuple is needed again, and where the new slot value was just computed and so is at the top of the stack. For example, consider the case where you want to create a tuple and fill in the slots with literals. The following version uses setters:"
{ $code
    "<email>"
    "    \"Happy birthday\" >>subject"
    "    { \"bob@bigcorp.com\" } >>to"
    "    \"alice@bigcorp.com\" >>from"
    "send-email"
}
"The following uses writers, and requires some stack shuffling:"
{ $code
    "<email>"
    "    \"Happy birthday\" over subject<<"
    "    { \"bob@bigcorp.com\" } over to<<"
    "    \"alice@bigcorp.com\" over from<<"
    "send-email"
}
"Even if some of the slot values come from the stack underneath the tuple being constructed, setters win:"
{ $code
    "<email>"
    "    swap >>subject"
    "    swap >>to"
    "    \"alice@bigcorp.com\" >>from"
    "send-email"
}
"The above has less shuffling than the writer version:"
{ $code
    "<email>"
    "    [ subject<< ] keep"
    "    [ to<< ] keep"
    "    \"alice@bigcorp.com\" over from<<"
    "send-email"
}
"The changer word abstracts a common pattern where a slot value is read then stored again; so the following is not idiomatic code:"
{ $code
    "find-manager"
    "    dup salary>> 0.75 * >>salary"
}
"The following version is preferred:"
{ $code
    "find-manager"
    "    [ 0.75 * ] change-salary"
}
{ $see-also "slots" "mirrors" } ;

ARTICLE: "slot-initial-values" "Initial values of slots"
"An initial value for a slot can be specified with the " { $link initial: } " slot declaration attribute. For certain classes, the initial value is optional; in these cases, it does not need to be specified. For others, it is required. Initial values can be used independently of class declaration, but if specified, the value must satisfy the class predicate."
$nl
"The following classes have default initial values:"
{ $table
    { { { $link f } } { $link f } }
    { { { $link fixnum } } { $snippet "0" } }
    { { { $link float } } { $snippet "0.0" } }
    { { { $link string } } { $snippet "\"\"" } }
    { { { $link byte-array } } { $snippet "B{ }" } }
    { { { $link pinned-alien } } { $snippet "BAD-ALIEN" } }
}
"All other classes are handled with one of two cases:"
{ $list
    { "If the class is a union or mixin class which " { $emphasis "contains" } " one of the above known classes, then the initial value of the class is that of the known class, with preference given to classes earlier in the list. For example, if the slot is declared " { $link object } " (this is the default), the initial value is " { $link f } ". Similarly for " { $link sequence } " and " { $link assoc } "." }
    { "If the class is a tuple class, the initial value of the slot is a new, shared instance of the class created with " { $link new } "." }
    { "Otherwise, a " { $link bad-initial-value } " error is thrown. In this case, an initial value must be specified explicitly using " { $link initial: } "." }
}
"A word can be used to check if a class has an initial value or not:"
{ $subsections
    initial-value
    initial-value*
    check-initial-value
    bad-initial-value
} ;

ARTICLE: "slots" "Low-level slot operations"
"The " { $vocab-link "slots" } " vocabulary contains words for introspecting the slots of an object. A " { $emphasis "slot" } " is a component of an object which can store a value."
$nl
{ $link "tuples" } " are composed entirely of slots, and instances of " { $link "builtin-classes" } " consist of slots together with intrinsic data."
$nl
"The " { $snippet "\"slots\"" } " word property of built-in and tuple classes holds an array of " { $emphasis "slot specifiers" } " describing the slot layout of each instance."
{ $subsections
    slot-spec
    <slot-spec>
    make-slot
    make-slots
    finalize-slots
    peel-off-name
    peel-off-class
    init-slot-class
    peel-off-attributes
    bad-slot-attribute
}
"Reader and writer words and their methods form classes:"
{ $subsections
    reader
    reader-method
    writer
    writer-method
}
"The four words associated with a slot can be looked up in the " { $vocab-link "accessors" } " vocabulary:"
{ $subsections
    reader-word
    writer-word
    setter-word
    changer-word
}
"Looking up a slot by name:"
{ $subsections
    slot-named
    slot-named*
}
"Type checking slot values:"
{ $subsections
    check-slot-value
    instance-check-quot
    bad-slot-value
    define-typecheck
}
"Defining slots dynamically:"
{ $subsections
    define-reader-generic
    define-reader
    reader-quot
    reader-props
    define-writer-generic
    define-writer
    writer-quot
    writer-props
    define-setter
    define-changer
    define-slot-methods
    define-accessors
    define-protocol-slot
}
"Unsafe slot access:"
{ $subsections
    slot
    set-slot
}
{ $see-also "accessors" "mirrors" } ;

ABOUT: "slots"

HELP: bad-initial-value
{ $error-description "Thrown by " { $link POSTPONE: TUPLE: } " if a slot has an impossible initial value."
  { $examples
    { $unchecked-example
      "TUPLE: a { b integer initial: \"invalid\" } ;"
      "1: TUPLE: a { b integer initial: \"invalid\" } ;"
      "                                              ^"
      "Incompatible initial value"
      "name          \"b\""
      "initial-value \"invalid\""
      "class         integer"
      ""
      "Type :help for debugging help."
    }
  }
} ;

HELP: slot-spec
{ $class-description "A slot specification. The " { $snippet "\"slots\"" } " word property of " { $link builtin-class } " and " { $link tuple-class } " instances holds sequences of slot specifications."
$nl
"The slots of a slot specification are:"
{ $list
    { { $snippet "name" } " - a " { $link string } " identifying the slot." }
    { { $snippet "offset" } " - an " { $link integer } " offset specifying where the slot value is stored inside instances of the relevant class. This is an implementation detail." }
    { { $snippet "class" } " - a " { $link class } " declaring the set of possible values for the slot." }
    { { $snippet "initial" } " - an initial value for the slot." }
    { { $snippet "read-only" } " - a boolean indicating whether the slot is read only or not. Read only slots do not have a writer method associated with them." }
} } ;

HELP: define-typecheck
{ $values { "class" class } { "generic" "a generic word" } { "quot" quotation } { "props" "an assoc of word properties" } }
{ $description
    "Defines a generic word with the " { $link standard-combination } " using dispatch position 0, and having one method on " { $snippet "class" } "."
    $nl
    "This creates a definition analogous to the following code:"
    { $code
        "GENERIC: generic"
        "M: class generic quot ;"
    }
    "It checks if the top of the stack is an instance of " { $snippet "class" } ", and if so, executes the quotation."
}
{ $notes "This word is used internally to wrap unsafe low-level code in a type-checking stub." } ;

HELP: define-reader
{ $values { "class" class } { "slot-spec" slot-spec } }
{ $description "Defines a reader word to read a slot specified by " { $snippet "slot-spec" } "." }
$low-level-note ;

HELP: define-writer
{ $values { "class" class } { "slot-spec" slot-spec } }
{ $description "Defines a generic word " { $snippet "writer" } " to write a new value to a slot specified by " { $snippet "slot-spec" } "." }
$low-level-note ;

HELP: define-slot-methods
{ $values { "class" class } { "slot-spec" slot-spec } }
{ $description "Defines a reader, writer, setter and changer for a slot specified by " { $snippet "slot-spec" } "." }
$low-level-note ;

HELP: define-accessors
{ $values { "class" class } { "specs" { $sequence slot-spec } } }
{ $description "Defines slot methods." }
$low-level-note ;

HELP: slot
{ $values { "obj" object } { "m" "a non-negative fixnum" } { "value" object } }
{ $description "Reads the object stored at the " { $snippet "n" } "th slot of " { $snippet "obj" } "." }
{ $warning "This word is in the " { $vocab-link "slots.private" } " vocabulary because it does not perform type or bounds checks, and slot numbers are implementation detail." } ;

HELP: set-slot
{ $values { "value" object } { "obj" object } { "n" "a non-negative fixnum" } }
{ $description "Writes " { $snippet "value" } " to the " { $snippet "n" } "th slot of " { $snippet "obj" } "." }
{ $warning "This word is in the " { $vocab-link "slots.private" } " vocabulary because it does not perform type or bounds checks, and slot numbers are implementation detail." } ;

HELP: slot-named
{ $values { "name" string } { "specs" { $sequence slot-spec } } { "spec/f" { $maybe slot-spec } } }
{ $description "Outputs the " { $link slot-spec } " with the given name." } ;

HELP: slot-named*
{ $values { "name" string } { "specs" { $sequence slot-spec } } { "offset" { $maybe integer } } { "spec/f" { $maybe slot-spec } } }
{ $description "Searches " { $snippet "specs" } " for a " { $link slot-spec } " named " { $snippet "name" } ", outputting its index " { $snippet "offset" } " and the matching " { $link slot-spec } ", or " { $link f } " and " { $link f } " if not found." } ;

HELP: <slot-spec>
{ $values { "slot-spec" slot-spec } }
{ $description "Constructs a new " { $link slot-spec } " with its " { $snippet "class" } " slot initialized to " { $link object } "." } ;

HELP: reader
{ $class-description "The class of slot reader generic words created in the " { $vocab-link "accessors" } " vocabulary." } ;

HELP: reader-method
{ $class-description "The class of methods defined on slot " { $link reader } " generic words." } ;

HELP: writer
{ $class-description "The class of slot writer generic words created in the " { $vocab-link "accessors" } " vocabulary." } ;

HELP: writer-method
{ $class-description "The class of methods defined on slot " { $link writer } " generic words." } ;

HELP: reader-word
{ $values { "name" string } { "word" word } }
{ $description "Looks up or creates the slot reader generic word named " { $snippet "name>>" } " in the " { $vocab-link "accessors" } " vocabulary and marks it as a " { $link reader } "." } ;

HELP: reader-props
{ $values { "slot-spec" slot-spec } { "assoc" assoc } }
{ $description "Outputs an association mapping " { $snippet "\"reading\"" } " to " { $snippet "slot-spec" } ", used as the word properties for a " { $link reader-method } "." } ;

HELP: reader-quot
{ $values { "class" class } { "slot-spec" slot-spec } { "quot" quotation } }
{ $description "Outputs the implementation quotation for a slot reader method on " { $snippet "class" } " for " { $snippet "slot-spec" } "." }
$low-level-note ;

HELP: define-reader-generic
{ $values { "name" string } }
{ $description "Defines the simple generic reader word " { $snippet "name>>" } " in the " { $vocab-link "accessors" } " vocabulary." }
$low-level-note ;

HELP: writer-word
{ $values { "name" string } { "word" word } }
{ $description "Looks up or creates the slot writer generic word named " { $snippet "name<<" } " in the " { $vocab-link "accessors" } " vocabulary and marks it as a " { $link writer } "." } ;

HELP: writer-props
{ $values { "slot-spec" slot-spec } { "assoc" assoc } }
{ $description "Outputs an association mapping " { $snippet "\"writing\"" } " to " { $snippet "slot-spec" } ", used as the word properties for a " { $link writer-method } "." } ;

HELP: writer-quot
{ $values { "class" class } { "slot-spec" slot-spec } { "quot" quotation } }
{ $description "Outputs the implementation quotation for a slot writer method on " { $snippet "class" } " for " { $snippet "slot-spec" } ", checking or coercing the value via " { $link instance-check-quot } " before storing it." }
$low-level-note ;

HELP: define-writer-generic
{ $values { "name" string } }
{ $description "Defines the simple generic writer word " { $snippet "name<<" } " in the " { $vocab-link "accessors" } " vocabulary." }
$low-level-note ;

HELP: setter-word
{ $values { "name" string } { "word" word } }
{ $description "Looks up or creates the slot setter word named " { $snippet ">>name" } " in the " { $vocab-link "accessors" } " vocabulary." } ;

HELP: define-setter
{ $values { "name" string } }
{ $description "Defines the inline setter word " { $snippet ">>name" } " in the " { $vocab-link "accessors" } " vocabulary if it is not already defined." }
$low-level-note ;

HELP: changer-word
{ $values { "name" string } { "word" word } }
{ $description "Looks up or creates the slot changer word named " { $snippet "change-name" } " in the " { $vocab-link "accessors" } " vocabulary." } ;

HELP: define-changer
{ $values { "name" string } }
{ $description "Defines the inline changer word " { $snippet "change-name" } " in the " { $vocab-link "accessors" } " vocabulary if it is not already defined." }
$low-level-note ;

HELP: define-protocol-slot
{ $values { "name" string } }
{ $description "Defines the reader generic, writer generic, setter, and changer words for a protocol slot named " { $snippet "name" } ". This is the run-time equivalent of " { $link POSTPONE: SLOT: } "." } ;

HELP: bad-slot-value
{ $error-description "Thrown when attempting to store a value into a typed slot or construct a tuple with a value that is not an instance of the slot's declared class." } ;

HELP: check-slot-value
{ $values { "value" object } { "slot" slot-spec } }
{ $description "Checks that " { $snippet "value" } " is an instance of the class declared on " { $snippet "slot" } "." }
{ $errors "Throws a " { $link bad-slot-value } " error if " { $snippet "value" } " is not an instance of the slot's declared class." } ;

HELP: instance-check-quot
{ $values { "obj" classoid } { "quot" quotation } }
{ $description "Outputs a quotation that verifies (or coerces, for classes with a " { $snippet "\"coercer\"" } " word property) that the top of the stack is an instance of " { $snippet "obj" } ", throwing " { $link bad-slot-value } " otherwise." } ;

HELP: initial-value*
{ $values { "class" classoid } { "object" object } { "?" boolean } }
{ $description "Generic hook called by " { $link initial-value } " to compute a default initial value for " { $snippet "class" } ". Outputs the initial value and " { $link t } " if one exists, or " { $link f } " and " { $link f } " otherwise." } ;

HELP: initial-value
{ $values { "class" classoid } { "object" object } { "?" boolean } }
{ $description "Computes the default initial value for a slot declared with " { $snippet "class" } ". Outputs the initial value and " { $link t } " if a default exists, or " { $link f } " and " { $link f } " otherwise." } ;

HELP: make-slot
{ $values { "desc" "a slot name string, attribute array, or " { $link slot-spec } } { "slot-spec" slot-spec } }
{ $description "Converts a slot description into a validated " { $link slot-spec } "." } ;

HELP: make-slots
{ $values { "slots" sequence } { "specs" { $sequence slot-spec } } }
{ $description "Converts a sequence of slot descriptions into a sequence of " { $link slot-spec } " instances using " { $link make-slot } "." } ;

HELP: finalize-slots
{ $values { "specs" { $sequence slot-spec } } { "base" integer } }
{ $description "Assigns consecutive slot offsets starting at " { $snippet "base" } " to each " { $link slot-spec } " in " { $snippet "specs" } ", leaving " { $snippet "specs" } " on the stack." } ;

HELP: peel-off-name
{ $values { "slot-spec" slot-spec } { "array" array } }
{ $description "Sets the " { $snippet "name" } " slot of " { $snippet "slot-spec" } " to the first element of " { $snippet "array" } " and leaves the rest of " { $snippet "array" } " on the stack." } ;

HELP: init-slot-class
{ $values { "slot-spec" slot-spec } { "class" classoid } }
{ $description "Sets the " { $snippet "class" } " slot of " { $snippet "slot-spec" } " to " { $snippet "class" } " and populates its " { $snippet "initial" } " slot with the default " { $link initial-value } " of " { $snippet "class" } ", if one exists." } ;

HELP: peel-off-class
{ $values { "slot-spec" slot-spec } { "array" array } }
{ $description "If " { $snippet "array" } " is non-empty and its first element is a " { $link classoid } ", initializes " { $snippet "slot-spec" } "'s class using " { $link init-slot-class } " and leaves the rest of " { $snippet "array" } " on the stack." } ;

HELP: bad-slot-attribute
{ $error-description "Thrown by " { $link peel-off-attributes } " when an unrecognized attribute appears in a tuple slot specification." } ;

HELP: peel-off-attributes
{ $values { "slot-spec" slot-spec } { "array" array } }
{ $description "Consumes the next slot attribute (" { $link initial: } " or " { $link read-only } ") from " { $snippet "array" } " and applies it to " { $snippet "slot-spec" } "." }
{ $errors "Throws " { $link bad-slot-attribute } " if an unrecognized attribute key is encountered." } ;

HELP: check-initial-value
{ $values { "slot-spec" slot-spec } }
{ $description "Verifies that " { $snippet "slot-spec" } "'s initial value is an instance of its declared class, leaving " { $snippet "slot-spec" } " on the stack if valid." }
{ $errors "Throws a " { $link bad-initial-value } " error if the initial value is not an instance of the slot's declared class." } ;
