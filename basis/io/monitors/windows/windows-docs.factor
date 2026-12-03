USING: help.markup help.syntax ;
IN: io.monitors.windows

ARTICLE: "io.monitors.windows" "Windows file alteration monitoring"
"The " { $vocab-link "io.monitors.windows" } " vocabulary implements file and directory alteration monitoring on Windows using overlapped directory handles. It manages asynchronous change buffers through Win32 monitor ports." ;

ABOUT: "io.monitors.windows"
