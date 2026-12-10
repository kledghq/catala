#!/bin/sh
# On the host, after conformance-compile.sh: type checks every generated test
# program (strict TypeScript) and runs its test scopes. Generated code built
# with --autotest asserts that each result equals the interpreter's.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
TSC=${TSC:-$HOME/code/kledg/node_modules/.bin/tsc}
c=$root/_conformance
runner=$root/runtimes/typescript/dist/run-tests.js
for d in $(grep '^ok' $c/compile.txt | cut -d' ' -f2 | sed 's#/#__#g; s#\.catala_..$##'); do
  cp $root/kledg/examples/out/*_en.ts $root/kledg/examples/out/*_internal.ts $c/$d/ 2>/dev/null
done
mkdir -p $c/node_modules/@kledg && ln -sfn $root/runtimes/typescript $c/node_modules/@kledg/catala-runtime
echo '{"type":"module"}' > $c/package.json
cat > $c/tsconfig.json <<'J'
{ "compilerOptions": { "target": "ES2017", "lib": ["esnext"], "module": "NodeNext", "moduleResolution": "NodeNext",
    "strict": true, "skipLibCheck": true, "noEmitOnError": false },
  "include": ["*/*.ts"] }
J
(cd $c && $TSC -p . > tsc.log 2>&1)
pass=0; fail=0; : > $c/run.txt
for d in $(grep '^ok' $c/compile.txt | cut -d' ' -f2 | sed 's#/#__#g; s#\.catala_..$##'); do
  if (cd $c/$d && node $runner Main.js > run.log 2>&1); then pass=$((pass+1)); echo "pass $d" >> $c/run.txt
  else fail=$((fail+1)); echo "FAIL $d" >> $c/run.txt; fi
done
echo "type errors: $(grep -c 'error TS' $c/tsc.log) in $(grep 'error TS' $c/tsc.log | cut -d'(' -f1 | sort -u | wc -l | tr -d ' ') files"
echo "run: $pass passed, $fail failed"
