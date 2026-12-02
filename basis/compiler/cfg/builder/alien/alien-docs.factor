USING: alien alien.libraries compiler.cfg compiler.cfg.builder
compiler.cfg.instructions compiler.errors compiler.tree cpu.architecture help.markup
help.syntax literals make multiline sequences stack-checker.alien
strings ;
IN: compiler.cfg.builder.alien

HELP: callback-struct-return-area
{ $var-description "The virtual register holding a callback's incoming structure result pointer. It is kept separate from result areas for C calls emitted inside the callback." } ;

HELP: prepare-struct-caller
{ $values
    { "vregs" sequence } { "reps" sequence } { "return" "a C type" }
    { "vregs'" sequence } { "reps'" sequence }
    { "return-vreg/f" "a virtual register or f" } }
{ $description "Allocates an indirect structure result area when required. If " { $link struct-return-register } " is f, prepends the result pointer and its representation to the ordinary parameters, preserving their order. Otherwise, assigns the pointer to the dedicated result register." } ;

<<
STRING: ex-caller-return
USING: compiler.cfg.builder.alien make prettyprint ;
[
    T{ ##alien-invoke { reg-outputs { { 1 int-rep RAX } } } } ,
    T{ alien-invoke-params { return pointer: void } } caller-return
] { } make .
{
    T{ ##alien-invoke { reg-outputs { { 1 int-rep RAX } } } }
    T{ ##box-alien { dst 116 } { src 1 } { temp 115 } }
}
;
>>

HELP: caller-linkage
{ $values
  { "params" alien-node-params }
  { "symbol" string }
  { "dll/f" { $maybe dll } }
}
{ $description "This word gets the name and library to use when linking to a function in a dynamically loaded dll. It is assumed that the library exports the undecorated name, regardless of calling convention." } ;

HELP: caller-return
{ $values
  { "block" basic-block }
  { "params" alien-node-params }
  { "block'" basic-block }
}
{ $description "If the last alien call returns a value, then this word will emit instructions to box it into " { $snippet "block" } " and return the updated basic block." }
{ $examples { $unchecked-example $[ ex-caller-return ] } } ;

HELP: check-dlsym
{ $values { "symbol" string } { "library/f" { $maybe library } } }
{ $description "Checks that a symbol with the given name exists in the given library. Adds an error to the " { $link linkage-errors } " hash if not." } ;

HELP: emit-callback-body
{ $values
  { "block" basic-block }
  { "nodes" alien-node-params }
  { "block'" basic-block }
}
{ $description "Emits the nodes that forms the body of the alien callback." } ;

HELP: emit-callback-return
{ $values { "block" basic-block } { "params" alien-node-params } }
{ $description "Emits a " { $link ##callback-outputs } " instruction for the " { $link #alien-callback } " if needed." } ;

HELP: unbox-parameters
{ $values { "parameters" sequence } { "vregs" sequence } { "reps" sequence } }
{ $description "Unboxes a sequence of parameters to send to an ffi function." } ;

ARTICLE: "compiler.cfg.builder.alien"
"CFG node emitter for alien nodes"
"The " { $vocab-link "compiler.cfg.builder.alien" } " vocab implements " { $link emit-node } " methods for alien nodes."
$nl
"Words for alien callbacks:"
{ $subsections
  emit-callback-body
  emit-callback-return
} ;

ABOUT: "compiler.cfg.builder.alien"
