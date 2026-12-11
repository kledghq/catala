#!/bin/sh
# Inside the dev container: compiles every valid test program of the Catala
# test suite to TypeScript with --autotest (the interpreter's results become
# assertions in the generated code). One output directory per test file.
#
# Each test directory is copied to a scratch directory and the test is first
# run with clerk, which compiles the modules it uses (the interpreter needs
# them) and builds the standard library in the language of the file. The
# modules of the directory are compiled to TypeScript once and copied next to
# each test; external modules come from kledg/conformance-externals. Tests
# that expect an error (a "#return code" in their expected output) are
# listed as skipped.
out=/src/_conformance
work=/tmp/conformance
export PATH=/src/_install/bin:$PATH
# Refresh the installed compiler (the interpreter, used by --autotest, loads
# the stdlib built by clerk and checks it matches).
opam exec -- dune install --profile release --prefix /src/_install catala >/dev/null 2>&1
rm -rf $out $work; mkdir -p $out/_stdlib $work
PLUGINS=--plugin-dir=/src/_build/default/compiler/plugins

# The standard library in TypeScript: generated modules, then the hand-written
# implementations of its external modules.
(cd /src/stdlib && for f in *.catala_en *.catala_fr; do
  grep -m1 "^> Module" "$f" | grep -q external && continue
  m=$(grep -m1 "^> Module" "$f" | sed -E "s/> Module ([A-Za-z0-9_]+).*/\1/")
  catala typescript $PLUGINS --no-stdlib -I . "$f" -o $out/_stdlib/$m.ts >/dev/null 2>&1 || echo "stdlib: $f not compiled"
done)
cp /src/stdlib/typescript/*.ts $out/_stdlib/

# The file name the backend gives a module: accented letters lose their accent
# (Utf_çédille is imported from ./Utf_cedille.js).
modname() {
  grep -m1 "^> Module" "$1" | sed -E "s/> Module ([^ ]+).*/\1/" |
    LC_ALL=C.UTF-8 sed "y/àâäçéèêëîïôöùûüÀÂÄÇÉÈÊËÎÏÔÖÙÛÜ/aaaceeeeiioouuuAAACEEEEIIOOUUU/"
}

slug() { echo "$1" | sed 's#/#__#g; s# #_#g; s#\.catala_..$##'; }

# Catala's test runner finds modules across the test directories (clerk.toml
# at the root): a test of tests/typing uses a module of tests/modules. Each
# scratch directory may use those of modules/good.
shared=$work/modules__good
cp -r /src/tests/modules/good $shared; mkdir -p $shared.ts

: > $out/compile.txt
find /src/tests -path "*good*" \( -name "*.catala_en" -o -name "*.catala_fr" \) | sort | while IFS= read -r f; do
  rel=${f#/src/tests/}
  d=$out/$(slug "$rel")
  if grep -q "^#return code" "$f"; then echo "skip $rel" >> $out/compile.txt; continue; fi
  src=$(dirname "$f"); base=$(basename "$f")
  w=$work/$(slug "${src#/src/tests/}")
  mods=$w.ts
  if [ ! -d "$w" ]; then
    cp -r "$src" "$w"
    mkdir -p "$mods"
    [ "$w" = "$shared" ] || printf '[project]\ninclude_dirs = [".", "../%s"]\n' "$(basename "$shared")" > "$w/clerk.toml"
  fi
  if grep -m1 "^> Module" "$f" | grep -q external; then
    echo "external $rel" >> $out/compile.txt; continue
  fi
  mkdir -p "$d"
  (cd "$w" && clerk run "$base") > "$d/clerk.log" 2>&1
  # The modules clerk built for this test, each compiled once (external ones
  # are hand-written).
  for g in "$w"/_build/*.catala_en "$w"/_build/*.catala_fr; do
    [ -e "$g" ] || continue
    m=$(modname "$g")
    [ -n "$m" ] || continue
    [ -e "$mods/$m.ts" ] && continue
    if grep -m1 "^> Module" "$g" | grep -q external; then
      cp "/src/kledg/conformance-externals/$m.ts" "$mods/" 2>/dev/null
    else
      (cd "$w/_build" && catala typescript $PLUGINS --stdlib=libcatala -I . "$(basename "$g")" -o "$mods/$m.ts") >/dev/null 2>&1
    fi
  done
  if (cd "$w/_build" && catala typescript $PLUGINS --stdlib=libcatala -I . --autotest "$base" -o "$d/Main.ts") > "$d/compile.log" 2>&1; then
    cp "$mods"/*.ts "$d/" 2>/dev/null
    # The test's own module, if it is one, is Main.ts: no second copy.
    m=$(modname "$f")
    [ -n "$m" ] && cp "$d/Main.ts" "$d/$m.ts"
    # Modules found in modules/good (see above), generated or hand-written.
    for i in $(grep -o 'from "\./[A-Za-z0-9_]*\.js"' "$d/Main.ts" | sed 's#from "\./##; s#\.js"##'); do
    [ -e "$d/$i.ts" ] || [ -e "$out/_stdlib/$i.ts" ] || cp "$shared.ts/$i.ts" "/src/kledg/conformance-externals/$i.ts" "$d/" 2>/dev/null
    done
    echo "ok $rel" >> $out/compile.txt
  else
    echo "FAIL $rel" >> $out/compile.txt
  fi
done
echo "compiled: $(grep -c '^ok' $out/compile.txt), failed: $(grep -c '^FAIL' $out/compile.txt), skipped (expected errors): $(grep -c '^skip' $out/compile.txt), external (hand-written): $(grep -c '^external' $out/compile.txt)"
