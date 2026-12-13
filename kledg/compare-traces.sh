#!/bin/sh
# Compares the JSON execution traces of the TypeScript backend with those of
# the OCaml backend and of the interpreter, for every test scope of
# tests/trace. The two references differ in places (compiled code reports some
# positions and values differently, and orders some exceptions differently),
# so matching either counts. The interpreter's error messages also differ from
# the OCaml runtime's, which the TypeScript runtime follows: a trace equal to
# the interpreter's apart from those is reported apart. Scopes
# of tests/trace/bad are made test scopes in a copy. Run in the dev image:
#   kledg/in-dev-image.sh kledg/compare-traces.sh
out=_build/trace-diff
bad=_conformance/trace-bad
rm -rf $out $bad; mkdir -p $out $bad
for f in tests/trace/bad/*.catala_en; do
  sed 's/^declaration scope/#[test]\ndeclaration scope/' "$f" > $bad/$(basename "$f")
done
fail=0
for f in tests/trace/good/*.catala_en $bad/*.catala_en; do
  n=$(basename "$f" .catala_en)
  for s in $(grep -A1 '^#\[test\]' "$f" | sed -n 's/^declaration scope \([A-Za-z0-9_]*\).*/\1/p'); do
    catala interpret -s "$s" --trace --trace-format=json "$f" 2>/dev/null | grep '^\[{' > $out/interp-$n-$s.json
    clerk run -I $bad "$f" --backend ocaml --trace -s "$s" 2>/dev/null | grep '^\[{' > $out/ocaml-$n-$s.json
    clerk run -I $bad "$f" --backend typescript --trace -s "$s" 2>/dev/null | grep '^\[{' > $out/ts-$n-$s.json
    if [ -s $out/ts-$n-$s.json ] && cmp -s $out/ocaml-$n-$s.json $out/ts-$n-$s.json
    then echo "same as OCaml        $f $s"
    elif [ -s $out/ts-$n-$s.json ] && cmp -s $out/interp-$n-$s.json $out/ts-$n-$s.json
    then echo "same as interpreter  $f $s"
    elif [ -s $out/ts-$n-$s.json ] && sed 's/,"message":"[^"]*"//g' $out/interp-$n-$s.json \
        | cmp -s - "$(sed 's/,"message":"[^"]*"//g' $out/ts-$n-$s.json > $out/nomsg.json; echo $out/nomsg.json)"
    then echo "same as interpreter, but the error message is the OCaml runtime's  $f $s"
    else echo "DIFFERENT            $f $s"; fail=1
    fi
  done
done
exit $fail
