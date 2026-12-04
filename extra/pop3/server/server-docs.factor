USING: help.markup help.syntax ;
IN: pop3.server

ARTICLE: "pop3.server" "Mock POP3 test server"
"The " { $vocab-link "pop3.server" } " vocabulary implements a mock POP3 server for testing mail retrieval clients. It outputs its listening port via start-pop3-server and responds to standard POP3 commands such as USER, PASS, STAT, and LIST." ;

ABOUT: "pop3.server"
