USING: help.markup help.syntax ;
IN: benchmark.cuckoo-filters

ARTICLE: "benchmark.cuckoo-filters" "Cuckoo filter insertion and lookup benchmark"
"The " { $vocab-link "benchmark.cuckoo-filters" } " vocabulary benchmarks inserting 2,000 little-endian keys into a cuckoo filter repeatedly and running 10,000 hit lookups and 100,000 miss lookups." ;

ABOUT: "benchmark.cuckoo-filters"
