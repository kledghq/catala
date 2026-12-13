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
| `compiler/scalc/to_typescript.ml` | Code generator on the statement calculus (Scalc), modelled on the Python backend; `catala typescript` in `compiler/driver.ml`. |
| `runtimes/typescript/` | `@catala-lang/catala-runtime`: values, operators, dates (port of Dates_calc), default-logic errors with law positions, test runner. |
| `stdlib/typescript/` | Hand-written implementations of the five external stdlib modules, ported from `stdlib/ocaml`. |
| `build_system/clerk_backend/typescript.ml` | `clerk` backend: builds the runtime with `tsc`, links each test with its modules, runs it with `node`. |
| `tests/modules/good/typescript/` | Hand-written external modules of Catala's test suite (ported from the Python ones). |
| `kledg/dev.Dockerfile` | arm64 image with OCaml 5.3 and Catala's build dependencies; the source tree is mounted at `/src`. |
| `kledg/compile.sh` | Rebuilds the compiler and compiles one Catala file to TypeScript. |
| `kledg/in-dev-image.sh` | Runs a command in the dev image with `tsc` available (mounted from a host `node_modules`). |

## Usage

```sh
docker build --platform linux/arm64 -t kledg-catala-dev -f kledg/dev.Dockerfile .   # once (context: a dir with catala.opam, dates_calc.opam)
docker run --rm -v "$PWD":/src kledg-catala-dev sh -c 'opam exec -- dune build -p catala @install && opam exec -- dune install --profile release --prefix /src/_install catala'
kledg/compile.sh kledg/examples Franchise.catala_en out/Franchise.ts
```

## Conformance

The backend is wired into `clerk` like Python and Java, so Catala's own test
suite runs on it unchanged:

```sh
kledg/in-dev-image.sh 'clerk test tests --backend typescript'
```

`clerk` compiles each `#[test]` scope with the interpreter's results embedded
as assertions (`--autotest`), type checks the generated TypeScript with
`tsc --strict`, then runs it with `node`. External modules are looked up in a
`typescript/` directory next to their declaration; `catala typescript
--gen-external` writes a template.

State on 2026-12-12: 213 of 213 tests pass. A planted bug in the runtime's
rational addition makes 2 of the 7 `dec` and `arithmetic` tests fail, so the
check is effective.

## Execution traces

With `--trace`, the generated code records the execution trace that the
interpreter prints with `--trace --trace-format=json`, and `run-tests.js
--trace` (or `clerk run --backend typescript --trace`) prints it. The static
part of each element is serialized at compile time by the OCaml runtime's own
printer; values are serialized by functions generated from their types.

```sh
kledg/in-dev-image.sh kledg/compare-traces.sh
```

compares the traces of `tests/trace` (the scopes of `tests/trace/bad` are made
test scopes in a copy) with the OCaml backend's and the interpreter's. On
2026-12-13, all 10 scopes match one of them exactly, except that in
`assertion_inner` the error message has the OCaml runtime's wording ("an
assertion doesn't hold") where the interpreter says "Assertion failed". The
two references also disagree with each other: compiled code reports some
positions and values differently, the OCaml backend orders exceptions with the
same label differently, and it does not evaluate the right operand of a `or`
whose left one is true.

Two fixes in Scalc, shared with the Python and Java backends, got
`bit_of_everything` and `let_in` there: elements whose value is a function now
carry `"<function>"` (Scalc used to drop the value), and an element's position
is the traced expression's, as in the interpreter (it differed for `let`). The
Python trace of `bit_of_everything` now equals the interpreter's too. The Java
runtime gets a `CatalaTrace.end` for functions; it is not compiled locally
(the dev image has no JDK), so the upstream CI is its first check.

## Known gaps

- JSON input is supported for values of external types only (each external
  module exports `<Type>FromJson`); the runtime compares external values with
  `===` on strings, by content on Maps, or through the `R.EQUAL` / `R.COMPARE`
  methods a value defines.
- Scope functions take Catala's raw input structures; a friendlier API for
  Kledg (plain inputs, typed outputs, cited sources) is still to design.
