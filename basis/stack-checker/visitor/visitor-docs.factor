USING: compiler.tree help.markup help.syntax kernel sequences vectors
;
IN: stack-checker.visitor

HELP: stack-visitor
{ $var-description { $link vector } " that collects tree nodes when the SSA tree is built." } ;

HELP: #>r,
{ $values { "inputs" sequence } { "outputs" sequence } }
{ $description "Emits a " { $link #shuffle } " node that copies values from the data stack to the retain stack. This node is primarily output by the " { $link dip } " word and its relatives." }
{ $examples
  { $example
    "USING: namespaces prettyprint stack-checker.visitor ;"
    "V{ } stack-visitor set { 123 } { 124 } #>r, stack-visitor get ."
    "V{\n    T{ #shuffle\n        { mapping AL{ { 124 123 } } }\n        { in-d { 123 } }\n        { out-r { 124 } }\n    }\n}"
  }
} ;

HELP: #drop,
{ $values { "values" sequence } }
{ $description "Outputs a " { $link #shuffle } " instruction which drops one or more values from the data stack." } ;

ARTICLE: "stack-checker.visitor" "Stack checker node visitor protocol"
"The " { $vocab-link "stack-checker.visitor" } " vocabulary defines the node visitor protocol and hook words used by the stack checker to emit operations."
{ $subsections
    stack-visitor
    #>r,
    #drop,
} ;

ABOUT: "stack-checker.visitor"
