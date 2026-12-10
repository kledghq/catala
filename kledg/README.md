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
docker run --rm -v "$PWD":/src kledg-catala-dev sh -c 'opam exec -- dune build --profile release @install; opam exec -- dune install --profile release --prefix /src/_install catala'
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

State on 2026-12-10: 181 valid test programs; 148 compile and all 148 pass
(strict type check, 0 errors). The 33 others fail for harness reasons (French
stdlib and multi-module tests not prepared for the interpreter, 3 external
modules that need hand-written code, 1 typing error to investigate). A planted
rounding bug in the runtime makes 3 tests fail, so the check is effective.

## Known gaps

- JSON input (`ValueFromJson`) and execution traces are not supported.
- Multi-module projects and French stdlib not yet wired into the harness.
- Scope functions take Catala's raw input structures; a friendlier API for
  Kledg (plain inputs, typed outputs, cited sources) is still to design.
