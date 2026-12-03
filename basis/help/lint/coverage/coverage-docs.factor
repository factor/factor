! Copyright (C) 2026 Factor contributors.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax kernel sequences strings ;
IN: help.lint.coverage

HELP: vocab-doc-report
{ $class-description "A tuple summarizing documentation coverage for a single vocabulary, with slots:"
    { $slots
        { "vocab" "the vocabulary name" }
        { "summary?" { "whether the vocabulary has a non-empty " { $snippet "summary.txt" } } }
        { "about?" { "whether the vocabulary declares an " { $link POSTPONE: ABOUT: } " article" } }
        { "undocumented" { "a sequence of public words missing explicit " { $link POSTPONE: HELP: } " definitions" } }
        { "unlinked" "a sequence of documented words not linked from any article" }
    }
} ;

HELP: word-needs-help?
{ $values { "word" "a word" } { "?" boolean } }
{ $description "Tests whether " { $snippet "word" } " lacks explicit " { $link POSTPONE: HELP: } " documentation and is not auto-documented (such as a class predicate or alias)." } ;

HELP: undocumented-words
{ $values { "vocab" "a vocabulary specifier" } { "seq" sequence } }
{ $description "Returns all public words in " { $snippet "vocab" } " for which " { $link word-needs-help? } " returns true." } ;

HELP: vocab-coverage
{ $values { "vocab" "a vocabulary specifier" } { "report" vocab-doc-report } }
{ $description "Computes a " { $link vocab-doc-report } " for " { $snippet "vocab" } "." } ;

HELP: coverage-complete?
{ $values { "report" vocab-doc-report } { "?" boolean } }
{ $description "Returns true when " { $snippet "report" } " has a summary, an " { $link POSTPONE: ABOUT: } " article, no undocumented public words, and no unlinked documented words." } ;

HELP: root-coverage
{ $values { "root" string } { "reports" sequence } }
{ $description "Computes a sequence of " { $link vocab-doc-report } " tuples for every loadable vocabulary in the vocabulary root " { $snippet "root" } "." } ;

HELP: prefix-coverage
{ $values { "prefix" string } { "reports" sequence } }
{ $description "Computes a sequence of " { $link vocab-doc-report } " tuples for every loadable vocabulary matching " { $snippet "prefix" } "." } ;

HELP: coverage-report
{ $values { "target" string } { "reports" sequence } }
{ $description "Dispatches to " { $link root-coverage } " if " { $snippet "target" } " is a vocabulary root, or " { $link prefix-coverage } " otherwise." } ;

HELP: print-coverage-summary
{ $values { "reports" sequence } }
{ $description "Prints aggregate documentation coverage counts for " { $snippet "reports" } "." } ;

HELP: print-coverage-gaps
{ $values { "reports" sequence } }
{ $description "Prints one line per incomplete " { $link vocab-doc-report } " in " { $snippet "reports" } "." } ;

HELP: check-coverage-main
{ $description "Command-line entry point that prints documentation coverage reports for the specified roots or prefixes (defaulting to " { $snippet "\"resource:core\"" } ") and exits with status 0 if all are complete or 1 otherwise." } ;

ARTICLE: "help.lint.coverage" "Documentation coverage audit tool"
"The " { $vocab-link "help.lint.coverage" } " vocabulary audits vocabularies for missing " { $snippet "summary.txt" } " files, missing " { $link POSTPONE: ABOUT: } " declarations, undocumented public words, and unlinked documented words."
{ $subsections
    vocab-doc-report
    word-needs-help?
    undocumented-words
    vocab-coverage
    coverage-complete?
    root-coverage
    prefix-coverage
    coverage-report
    print-coverage-summary
    print-coverage-gaps
    check-coverage-main
}
{ $see-also "help.lint" } ;

ABOUT: "help.lint.coverage"
