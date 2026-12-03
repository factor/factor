! Copyright (C) 2009 Daniel Ehrenberg.
! See https://factorcode.org/license.txt for BSD license.
USING: alien byte-arrays help.markup help.syntax io math
sequences strings ;
IN: io.streams.sequence

HELP: >sequence-stream<
{ $values { "stream" "a sequence input stream" } { "i" integer } { "underlying" sequence } }
{ $description "Extracts the current index " { $snippet "i" } " and the underlying sequence from a sequence-backed input stream." } ;

HELP: sequence-read1
{ $values { "stream" "a sequence input stream" } { "elt/f" { $maybe "an element" } } }
{ $description "Reads a single element from a sequence-backed input stream and advances its position, returning " { $link f } " if the end of the underlying sequence has been reached." } ;

HELP: sequence-read-unsafe
{ $values { "n" "a non-negative integer" } { "buf" { $or c-ptr string } } { "stream" "a sequence input stream" } { "count" integer } }
{ $description "Reads up to " { $snippet "n" } " elements from a sequence-backed input stream into " { $snippet "buf" } ", advancing the stream position and returning the number of elements read." }
{ $warning "This word does not perform bounds checking on " { $snippet "buf" } "." } ;

HELP: sequence-read-until
{ $values { "seps" sequence } { "stream" "a sequence input stream" } { "seq" { $or byte-array string f } } { "sep/f" { $maybe "an element" } } }
{ $description "Reads elements from a sequence-backed input stream until one of the elements in " { $snippet "seps" } " is encountered or the end of the underlying sequence is reached." } ;

HELP: sequence-seek
{ $values { "n" integer } { "seek-type" "a seek singleton" } { "stream" "a sequence input stream" } }
{ $description "Seeks a sequence-backed input stream to the position specified by " { $snippet "n" } " and " { $snippet "seek-type" } " (" { $link seek-absolute } ", " { $link seek-relative } ", or " { $link seek-end } ")." }
{ $errors "Throws a " { $link bad-seek-type } " error if " { $snippet "seek-type" } " is not a valid seek singleton." } ;

ARTICLE: "io.streams.sequence" "Sequence streams"
"The " { $vocab-link "io.streams.sequence" } " vocabulary provides shared stream protocol helper words for input streams backed by a sequence with " { $snippet "underlying" } " and " { $snippet "i" } " slots, as well as output stream methods for growable sequences."
{ $subsections
    >sequence-stream<
    sequence-read1
    sequence-read-unsafe
    sequence-read-until
    sequence-seek
} ;

ABOUT: "io.streams.sequence"
