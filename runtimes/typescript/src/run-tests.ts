// Runs the test scopes (#[test]) of a generated module, as `clerk test
// --backend typescript` expects: for each scope, a line
// "[RESULT] Scope <name> executed successfully." and, unless --test is given,
// its output. Stops at the first error, with exit code 1. Usage:
//   node run-tests.js path/to/Module.js [--test] [Scope ...]
import { CatalaError, show } from './runtime.js'

// Node globals, typed here so that the runtime needs no @types/node.
interface NodeProcess {
  argv: string[]
  exitCode?: number
  cwd(): string
}
const proc = (globalThis as unknown as { process: NodeProcess }).process
const out = (globalThis as unknown as { console: { log(s: string): void; error(s: string): void } }).console

const args = proc.argv.slice(2)
const test = args.includes('--test')
const [file, ...only] = args.filter((a) => a !== '--test')
if (!file) {
  out.error('usage: run-tests <module.js> [--test] [scope...]')
  proc.exitCode = 2
} else {
  const url = new URL(file, `file://${proc.cwd()}/`).href
  const mod = (await import(url)) as { __tests?: Record<string, () => unknown> }
  for (const [name, run] of Object.entries(mod.__tests ?? {})) {
    if (only.length && !only.includes(name)) continue
    let result: unknown
    try {
      result = run()
    } catch (e) {
      out.error(`[ERROR] ${e instanceof CatalaError ? e.message : String(e)}`)
      proc.exitCode = 1
      break
    }
    out.error(`[RESULT] Scope ${name} executed successfully.`)
    if (!test) out.log(show(result))
  }
}
