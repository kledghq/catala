Hand-written TypeScript implementations of the external modules of Catala's
test suite (tests/modules/good: modules marked `external`), ported from the
Python and OCaml ones next to them. kledg/conformance-compile.sh copies them
next to the generated code of the tests that use them. A template for a new
one: `catala typescript --gen-external module.catala_en`.
