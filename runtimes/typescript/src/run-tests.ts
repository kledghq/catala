// Runs the test scopes (#[test]) of a generated module, as `clerk test
// --backend typescript` expects: for each scope, a line
// "[RESULT] Scope <name> executed successfully." and, unless --test is given,
// its output. With --trace (code compiled with --trace), each scope's
// execution trace is printed first, as JSON, even when the scope fails. Stops
// at the first error, with exit code 1. Usage:
//   node run-tests.js path/to/Module.js [--test] [--trace] [Scope ...]
import { CatalaError, show } from './runtime.js'
import { errorTrace, resetTrace, traceJson } from './trace.js'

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
const trace = args.includes('--trace')
const [file, ...only] = args.filter((a) => a !== '--test' && a !== '--trace')
if (!file) {
  out.error('usage: run-tests <module.js> [--test] [--trace] [scope...]')
  proc.exitCode = 2
} else {
  const url = new URL(file, `file://${proc.cwd()}/`).href
  const mod = (await import(url)) as { __tests?: Record<string, () => unknown> }
  for (const [name, run] of Object.entries(mod.__tests ?? {})) {
    if (only.length && !only.includes(name)) continue
    let result: unknown
    if (trace) resetTrace()
    try {
      result = run()
    } catch (e) {
      if (trace) {
        errorTrace(e)
        out.log(traceJson())
      }
      out.error(`[ERROR] ${e instanceof CatalaError ? e.message : String(e)}`)
      proc.exitCode = 1
      break
    }
    if (trace) out.log(traceJson())
    out.error(`[RESULT] Scope ${name} executed successfully.`)
    if (!test) out.log(show(result))
  }
}
