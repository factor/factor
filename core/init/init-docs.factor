USING: help.markup help.syntax quotations strings words.symbol ;
IN: init

HELP: boot
{ $description "Called on startup as part of the boot quotation to initialize the runtime and prepare it for running user code." } ;

{ boot startup-quot set-startup-quot shutdown-quot set-shutdown-quot } related-words

HELP: startup-quot
{ $values { "quot" quotation } }
{ $description "Outputs the initial quotation called by the VM on startup." } ;

HELP: set-startup-quot
{ $values { "quot" quotation } }
{ $description "Sets the initial quotation called by the VM on startup. This quotation must begin with a call to " { $link boot } ". The image must be saved for changes to the boot quotation to take effect." }
{ $notes "The " { $link "tools.deploy" } " tool uses this word." } ;

HELP: shutdown-quot
{ $values { "quot" quotation } }
{ $description "Outputs the quotation called by the VM on shutdown." } ;

HELP: set-shutdown-quot
{ $values { "quot" quotation } }
{ $description "Sets the quotation called by the VM on shutdown." } ;

HELP: startup-hooks
{ $var-description "An association list mapping string identifiers to quotations to be run on startup." } ;

HELP: shutdown-hooks
{ $var-description "An association list mapping string identifiers to quotations to be run on shutdown." } ;

HELP: do-hooks
{ $values { "symbol" symbol } }
{ $description "Calls each hook quotation stored in the association list held in the variable named by " { $snippet "symbol" } "." } ;

HELP: do-startup-hooks
{ $description "Calls all initialization hook quotations." } ;

HELP: do-shutdown-hooks
{ $description "Calls all shutdown hook quotations." } ;

HELP: add-startup-hook
{ $values { "quot" quotation } { "name" string } }
{ $description "Registers a startup hook. The hook will always run when Factor is started. If the hook was not already defined, this word also calls it immediately." } ;

HELP: add-shutdown-hook
{ $values { "quot" quotation } { "name" string } }
{ $description "Registers a shutdown hook to be called when Factor exits." } ;

{ startup-hooks do-startup-hooks add-startup-hook add-shutdown-hook do-shutdown-hooks shutdown-hooks do-hooks } related-words

ARTICLE: "init" "Initialization and startup"
"When Factor starts, the first thing it does is call a word:"
{ $subsections boot }
"Next, initialization hooks are called:"
{ $subsections
    do-startup-hooks
    do-hooks
}
"Initialization hooks can be defined and are stored in a global variable:"
{ $subsections
    add-startup-hook
    startup-hooks
}
"Corresponding shutdown hooks may also be defined and are stored in a global variable:"
{ $subsections
    add-shutdown-hook
    shutdown-hooks
}
"The boot and shutdown quotations can be inspected and changed:"
{ $subsections
    startup-quot
    set-startup-quot
    shutdown-quot
    set-shutdown-quot
}
"When quitting Factor, shutdown hooks are called:"
{ $subsection do-shutdown-hooks } ;

ABOUT: "init"
