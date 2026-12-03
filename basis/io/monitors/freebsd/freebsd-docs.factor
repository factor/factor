USING: help.markup help.syntax ;
IN: io.monitors.freebsd

ARTICLE: "io.monitors.freebsd" "FreeBSD kqueue file alteration monitoring"
"The " { $vocab-link "io.monitors.freebsd" } " vocabulary implements FreeBSD file and directory alteration monitoring using kqueue vnode events. It tracks file metadata signatures and registers kevent watches on a kqueue descriptor." ;

ABOUT: "io.monitors.freebsd"
