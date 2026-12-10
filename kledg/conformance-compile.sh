#!/bin/sh
# Inside the dev container: compiles every valid test program of the Catala
# test suite to TypeScript with --autotest (the interpreter's results become
# assertions in the generated code). One output directory per test file.
out=/src/_conformance
export PATH=/src/_install/bin:$PATH
# Refresh the installed compiler and the clerk-compiled stdlib (the
# interpreter, used by --autotest, loads it and checks it matches).
opam exec -- dune install --profile release --prefix /src/_install catala >/dev/null 2>&1
(cd /src/kledg/examples && rm -rf _build && clerk run Franchise.catala_en >/dev/null)
rm -rf $out; mkdir -p $out
CATALA=/src/_build/default/compiler/catala.exe
for f in $(find /src/tests -path "*good*" \( -name "*.catala_en" -o -name "*.catala_fr" \) | sort); do
  rel=${f#/src/tests/}; d=$out/$(echo "$rel" | sed 's#/#__#g; s#\.catala_..$##')
  mkdir -p $d
  base=$(basename $f | sed 's/\.catala_..$//')
  if (cd $(dirname $f) && $CATALA typescript --plugin-dir=/src/_build/default/compiler/plugins \
        --stdlib=/src/kledg/examples/_build/libcatala -I . --autotest $(basename $f) -o $d/Main.ts) > $d/compile.log 2>&1; then
    echo "ok $rel" >> $out/compile.txt
  else
    echo "FAIL $rel" >> $out/compile.txt
  fi
done
grep -c "^ok" $out/compile.txt; grep -c "^FAIL" $out/compile.txt
