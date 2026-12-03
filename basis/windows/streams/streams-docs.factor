USING: help.markup help.syntax ;
IN: windows.streams

ARTICLE: "windows.streams" "Windows IStream wrapper for Factor streams"
"The " { $vocab-link "windows.streams" } " vocabulary wraps Factor stream objects in COM IStream interfaces by translating read and write operations into HRESULT-returning callbacks." ;

ABOUT: "windows.streams"
