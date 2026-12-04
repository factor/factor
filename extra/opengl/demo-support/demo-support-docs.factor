USING: help.markup help.syntax opengl.gl quotations ;
IN: opengl.demo-support

HELP: do-state
{ $values
  { "mode" GLenum }
  { "quot" quotation }
} { $description "Runs the quotation wrapped in a " { $link glBegin } "/" { $link glEnd } " block." } ;

ARTICLE: "opengl.demo-support" "Common OpenGL demo world support"
"The " { $vocab-link "opengl.demo-support" } " vocabulary provides shared camera and window scaffolding for OpenGL demos, including a world subclass tracking yaw, pitch, and viewing distance along with projection and orientation helpers." ;

ABOUT: "opengl.demo-support"
