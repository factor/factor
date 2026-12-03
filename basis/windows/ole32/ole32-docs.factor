! Copyright (C) 2016 Alexander Ilin.
! See https://factorcode.org/license.txt for BSD license.
USING: help.markup help.syntax kernel windows.kernel32 ;
IN: windows.ole32

HELP: create-guid
{ $values
    { "GUID" GUID }
}
{ $description "Generate a new random " { $link GUID } " value." } ;

ARTICLE: "windows.ole32" "Windows OLE32 FFI bindings"
"The " { $vocab-link "windows.ole32" } " vocabulary provides FFI bindings and type definitions for the Windows ole32 library. It declares COM-related types such as GUID and OLESTR aliases along with functions including CoInitialize, CoUninitialize, and CoCreateInstance." ;

ABOUT: "windows.ole32"
