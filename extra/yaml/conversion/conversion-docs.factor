! Copyright (C) 2014 Jon Harper.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax kernel strings ;
IN: yaml.conversion

HELP: yaml-merge
{ $var-description "Represents a !!merge key in a yaml document." } ;

HELP: yaml-value
{ $var-description "Represents a !!value key in a yaml document." } ;

ARTICLE: "yaml.conversion" "YAML type conversion and tag resolution"
"The " { $vocab-link "yaml.conversion" } " vocabulary implements YAML 1.2 core schema tag resolution patterns and type conversions for the libyaml-based YAML parser and emitter." ;

ABOUT: "yaml.conversion"
