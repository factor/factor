USING: help.markup help.syntax ;
IN: elevate.windows

ARTICLE: "elevate.windows" "Windows elevated permissions backend"
"The " { $vocab-link "elevate.windows" } " vocabulary implements the Windows backend for the elevate cross-platform permissions API. It runs commands with elevated privileges by invoking ShellExecuteW with the runas verb." ;

ABOUT: "elevate.windows"
