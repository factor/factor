USING: help.markup help.syntax ;
IN: io.launcher.unix.linux

ARTICLE: "io.launcher.unix.linux" "Linux pidfd process exit monitoring"
"The " { $vocab-link "io.launcher.unix.linux" } " vocabulary implements Linux process exit monitoring using pidfd_open and epoll. It registers one-shot epoll events for child process descriptors to wake process waiters." ;

ABOUT: "io.launcher.unix.linux"
