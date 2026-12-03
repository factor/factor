USING: classes.singleton help.markup help.syntax init kernel
math strings ;
IN: system

ABOUT: "system"

ARTICLE: "system" "System interface"
{ $subsections
    "cpu"
    "os"
    "ctrl-break"
}
"Getting the path to the Factor VM and image:"
{ $subsections
    vm-path
    image-path
}
"Getting VM version and build information:"
{ $subsections
    vm-info
    vm-version
    vm-git-label
    vm-git-ref
    vm-git-id
    vm-compiler
    vm-compile-time
}
"Getting a monotonically increasing nanosecond count:"
{ $subsections nano-count }
"Exiting the Factor VM:"
{ $subsections exit (exit) quit } ;

ARTICLE: "cpu" "Processor detection"
"Processor detection:"
{ $subsections cpu }
"Supported processors:"
{ $subsections
    x86.32
    x86.64
    arm.32
    arm.64
    ppc.32
    ppc.64
    riscv.32
    riscv.64
}
"Processor families:"
{ $subsections
    x86
    arm
    ppc
    riscv
} ;

ARTICLE: "os" "Operating system detection"
"Operating system detection:"
{ $subsections os }
"Supported operating systems:"
{ $subsections
    linux
    macos
    freebsd
    windows
}
"Operating system families:"
{ $subsections
    unix
    bsd
} ;

ARTICLE: "ctrl-break" "Ctrl-Break handler"
"There is one global handler available per Factor VM, disabled by default. When enabled, it starts a separate native thread and polls the keyboard for the Ctrl-Break combination. If user presses Ctrl-Break with one of the Factor windows active, the handler causes an exception to be thrown in the main thread, which allows user to interrupt a VM stuck in a busy loop."
$nl
"Due to specific implementation requirements, this facility is only available on Windows platforms. Namely, it needs the ability to poll the keyboard state while the input focus belongs to another thread."
$nl
"While the handler is active, it can interrupt any code in Factor VM, including sensitive or low-level functions. If this happens, chances are VM won't be able to recover. To prevent crashes, only enable the handler while user code is running in the foreground. Don't enable it in the background threads before yielding, don't have it enabled while GC is working, etc. Always make sure you can catch the exception it would produce."
$nl
"The listener can activate the Ctrl-Break handler while it's compiling and running user code interactively, so that user could interrupt an infinite loop. To allow the listener use this facility, add the following code to your " { $link ".factor-rc" } ":"
{ $code
    "USING: listener namespaces ;"
    "t handle-ctrl-break set-global"
}
$nl
"Managing the Ctrl-Break handler:"
{ $subsections enable-ctrl-break disable-ctrl-break } ;

HELP: x86.32
{ $class-description "Singleton class representing the 32-bit x86 (IA-32) processor architecture." } ;

HELP: x86.64
{ $class-description "Singleton class representing the 64-bit x86 (x86-64 / AMD64) processor architecture." } ;

HELP: x86
{ $class-description "Union class of " { $link x86.32 } " and " { $link x86.64 } "." } ;

HELP: arm.32
{ $class-description "Singleton class representing the 32-bit ARM processor architecture." } ;

HELP: arm.64
{ $class-description "Singleton class representing the 64-bit ARM (AArch64) processor architecture." } ;

HELP: arm
{ $class-description "Union class of " { $link arm.32 } " and " { $link arm.64 } "." } ;

HELP: ppc.32
{ $class-description "Singleton class representing the 32-bit PowerPC processor architecture." } ;

HELP: ppc.64
{ $class-description "Singleton class representing the 64-bit PowerPC processor architecture." } ;

HELP: ppc
{ $class-description "Union class of " { $link ppc.32 } " and " { $link ppc.64 } "." } ;

HELP: riscv.32
{ $class-description "Singleton class representing the 32-bit RISC-V processor architecture." } ;

HELP: riscv.64
{ $class-description "Singleton class representing the 64-bit RISC-V processor architecture." } ;

HELP: riscv
{ $class-description "Union class of " { $link riscv.32 } " and " { $link riscv.64 } "." } ;

HELP: cpu
{ $values { "class" singleton-class } }
{ $description
    "Outputs a singleton class with the name of the current CPU architecture."
} ;

HELP: windows
{ $class-description "Singleton class representing the Microsoft Windows operating system." } ;

HELP: macos
{ $class-description "Singleton class representing the Apple macOS operating system." } ;

HELP: linux
{ $class-description "Singleton class representing the Linux operating system." } ;

HELP: freebsd
{ $class-description "Singleton class representing the FreeBSD operating system." } ;

HELP: bsd
{ $class-description "Union class of BSD operating systems, including " { $link freebsd } "." } ;

HELP: unix
{ $class-description "Union class of Unix-like operating systems, including " { $link macos } ", " { $link linux } ", " { $link freebsd } ", and " { $link bsd } "." } ;

HELP: os
{ $values { "class" singleton-class } }
{ $description
    "Outputs a singleton class with the name of the current operating system family."
} ;

HELP: vm-version
{ $values { "string" string } }
{ $description "Outputs the version string of the currently running Factor VM." } ;

HELP: vm-git-label
{ $values { "string" string } }
{ $description "Outputs the Git label string recorded when the Factor VM was built, combining the branch or tag reference and commit identifier." } ;

HELP: vm-git-ref
{ $values { "string" string } }
{ $description "Outputs the Git branch or tag reference extracted from " { $link vm-git-label } "." } ;

HELP: vm-git-id
{ $values { "string" string } }
{ $description "Outputs the Git commit hash extracted from " { $link vm-git-label } "." } ;

HELP: vm-compiler
{ $values { "string" string } }
{ $description "Outputs a string identifying the C++ compiler used to build the Factor VM." } ;

HELP: vm-compile-time
{ $values { "string" string } }
{ $description "Outputs the build timestamp string of the Factor VM." } ;

HELP: vm-info
{ $values { "str" string } }
{ $description "Outputs a formatted summary string describing the Factor VM version, CPU architecture, build number, Git revision, compile timestamp, C++ compiler, and operating system." } ;

HELP: embedded?
{ $values { "?" boolean } }
{ $description "Tests if this Factor instance is embedded in another application." } ;

HELP: (exit)
{ $values { "n" "an integer exit code" } }
{ $description "Immediately terminates the Factor process with exit status " { $snippet "n" } ", without flushing streams or running " { $link shutdown-hooks } ". User code should normally call " { $link exit } " instead." } ;

HELP: exit
{ $values { "n" "an integer exit code" } }
{ $description "Flushes the current and global output and error streams, runs all " { $link shutdown-hooks } ", flushes the streams again, and then exits the Factor process. Flush errors are ignored so an unavailable stream does not prevent shutdown or flushing the other streams. If an error occurs when the shutdown hooks run, or when the process is about to terminate, the error is ignored and the process exits with status 255." } ;

HELP: quit
{ $description "Calls " { $link exit } " with a 0 exit code." } ;

HELP: nano-count
{ $values { "ns" integer } }
{ $description "Outputs a monotonically increasing count of nanoseconds elapsed since an arbitrary starting time. The difference of two calls to this word allows timing. This word is unaffected by system clock changes." }
{ $notes "This is a low-level word. The " { $vocab-link "tools.time" } " vocabulary defines words to time code execution time." } ;

HELP: image-path
{ $values { "path" "a pathname string" } }
{ $description "Outputs the pathname of the currently running Factor image." } ;

HELP: vm-path
{ $values { "path" "a pathname string" } }
{ $description "Outputs the pathname of the currently running Factor VM." } ;

HELP: enable-ctrl-break
{ $description "Enables the global Ctrl-Break handler. There is only one handler per Factor VM. If it is enabled, additional calls to enable-ctrl-break have no effect." }
{ $see-also disable-ctrl-break } ;

HELP: disable-ctrl-break
{ $description "Disables the global Ctrl-Break handler. There is one handler per Factor VM. If it is disabled, additional calls to disable-ctrl-break have no effect." }
{ $see-also enable-ctrl-break } ;
