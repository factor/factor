USING: help.markup help.syntax ;
IN: classes.tuple.change-tracking

ARTICLE: "classes.tuple.change-tracking" "Change-tracking tuple classes"
"The " { $vocab-link "classes.tuple.change-tracking" } " vocabulary provides tuple classes that automatically track when their slots have been modified. It overrides slot writer quotations to mark instances as changed and offers helpers to query, filter, or clear that flag." ;

ABOUT: "classes.tuple.change-tracking"
