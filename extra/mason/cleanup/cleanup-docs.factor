USING: help.markup help.syntax ;
IN: mason.cleanup

ARTICLE: "mason.cleanup" "Mason build artifact cleanup"
"The " { $vocab-link "mason.cleanup" } " vocabulary handles post-build cleanup for Mason build directories. It compresses boot images and test logs with bzip2 and deletes the cloned source tree unless debug mode is enabled." ;

ABOUT: "mason.cleanup"
