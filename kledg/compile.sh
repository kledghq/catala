#!/bin/sh
# Rebuilds the compiler and compiles a Catala file to TypeScript.
# Usage (from the repository root): kledg/compile.sh DIR FILE.catala_xx OUT.ts [catala options]
set -e
dir=$1; file=$2; out=$3; shift 3
docker run --rm -v "$(pwd)":/src kledg-catala-dev sh -c "
  opam exec -- dune build --profile release --ignore-promoted-rules compiler/catala.exe 2>&1 | head -30
  cd /src/$dir && /src/_build/default/compiler/catala.exe typescript \
    --stdlib=/src/stdlib $* $file -o $out"
