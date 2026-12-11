# TypeScript backend for Catala (Kledg experiment)

Goal: write French tax rules in Catala, next to the official text, and compile
them to typed TypeScript that the Kledg app imports as an internal package.

The official JavaScript route (OCaml backend + js_of_ocaml) silently truncates
integer literals above 2^31 (the OCaml backend prints them as native ints,
which are 32-bit under js_of_ocaml). This backend uses `bigint` for integers
and money (cents) and exact rationals for decimals.

## Pieces

| Path | What |
|---|---|
| `compiler/plugins/typescript.ml` | Code generator, a plugin on the statement calculus (Scalc), modelled on the Python backend. Registered as `catala typescript`. |
| `runtimes/typescript/` | `@kledg/catala-runtime`: values, operators, dates (port of Dates_calc), default-logic errors with law positions, test runner. |
| `stdlib/typescript/` | Hand-written implementations of the five external stdlib modules, ported from `stdlib/ocaml`. |
| `kledg/dev.Dockerfile` | arm64 image with OCaml 5.3 and Catala's build dependencies; the source tree is mounted at `/src`. |
| `kledg/compile.sh` | Rebuilds the plugin and compiles one Catala file to TypeScript. |
| `kledg/conformance-*.sh` | Compiles Catala's own test suite with `--autotest` and runs it. |

## Usage

```sh
docker build --platform linux/arm64 -t kledg-catala-dev -f kledg/dev.Dockerfile .   # once (context: a dir with catala.opam, dates_calc.opam)
docker run --rm -v "$PWD":/src kledg-catala-dev sh -c 'opam exec -- dune build -p catala @install && opam exec -- dune build --profile release --ignore-promoted-rules compiler/plugins/typescript.cmxs && opam exec -- dune install --profile release --prefix /src/_install catala'
kledg/compile.sh kledg/examples Franchise.catala_en out/Franchise.ts
```

## Conformance

`--autotest` makes the compiler run the interpreter on every `#[test]` scope and
embed its results as assertions in the generated code, so a run checks the
TypeScript output against the reference interpreter.

```sh
docker run --rm -v "$PWD":/src kledg-catala-dev /src/kledg/conformance-compile.sh
kledg/conformance-run.sh
```

Each test directory is copied to a scratch directory where `clerk run` builds
the modules and the stdlib (both languages) the interpreter needs; the modules
are compiled to TypeScript next to each test. External modules of the test
suite are implemented by hand in `kledg/conformance-externals/` (ported from
the Python ones); `catala typescript --gen-external` writes a template.

State on 2026-12-11: 179 valid test programs. 2 expect an error and are
skipped; 4 are external modules (hand-written). Of the 173 others, 172 compile
and all 172 pass (strict type check, 0 errors). The one left,
`typing/good/abstract`, uses an external module from another test directory
that clerk cannot build outside Catala's own test tree. A planted rounding bug
in the runtime makes 3 tests fail, so the check is effective.

## Known gaps

- Execution traces are not supported.
- JSON input is supported for values of external types only (each external
  module exports `<Type>FromJson`); the runtime compares external values with
  `===` on strings, by content on Maps, or through the `R.EQUAL` / `R.COMPARE`
  methods a value defines.
- Scope functions take Catala's raw input structures; a friendlier API for
  Kledg (plain inputs, typed outputs, cited sources) is still to design.
