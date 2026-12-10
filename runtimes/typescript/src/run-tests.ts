// Runs the test scopes (#[test]) of a generated module and prints each
// scope's output, or the Catala error it raised. Usage:
//   node dist/run-tests.js path/to/Module.js [Scope ...]
import { pathToFileURL } from 'node:url'
import { resolve } from 'node:path'
import { CatalaError, show } from './runtime.js'

const [file, ...only] = process.argv.slice(2)
if (!file) {
  console.error('usage: run-tests <module.js> [scope...]')
  process.exit(2)
}
const mod = (await import(pathToFileURL(resolve(file)).href)) as { __tests?: Record<string, () => unknown> }
let failed = 0
for (const [name, run] of Object.entries(mod.__tests ?? {})) {
  if (only.length && !only.includes(name)) continue
  try {
    console.log(`[RESULT] ${name} = ${show(run())}`)
  } catch (e) {
    failed++
    console.log(`[ERROR] ${name}: ${e instanceof CatalaError ? e.message : String(e)}`)
  }
}
process.exit(failed ? 1 : 0)
