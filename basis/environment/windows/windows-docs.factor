USING: help.markup help.syntax ;
IN: environment.windows

ARTICLE: "environment.windows" "Windows environment variables implementation"
"The " { $vocab-link "environment.windows" } " vocabulary implements environment variable operations on Windows for the environment vocabulary. It wraps Win32 APIs including GetEnvironmentVariable, SetEnvironmentVariable, and GetEnvironmentStrings to read, set, unset, and enumerate environment variables." ;

ABOUT: "environment.windows"
