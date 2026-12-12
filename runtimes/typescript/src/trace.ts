// Execution traces, for code compiled with --trace. The output is the JSON of
// the OCaml runtime (Catala_runtime.Json.trace), which the interpreter also
// prints with --trace-format=json.
//
// The compiler serializes the static part of each trace element (its kind and
// position) and passes it to [beginTrace]; the runtime adds the value, typed
// by a [Json] serializer that the compiler also generates, and the sub-trace.

import {
  CatalaError,
  CDate,
  Decimal,
  Duration,
  ERROR_MESSAGES,
  type Enum,
  isEnum,
  type Option,
  type SourcePosition,
} from './runtime.js'

/** Serializes a value to JSON. */
export type Json<T> = (v: T) => string

/** A JSON string, escaped as the OCaml runtime does. */
export function quote(s: string): string {
  let out = '"'
  for (const c of s) {
    const code = c.charCodeAt(0)
    if (c === '"' || c === '\\') out += '\\' + c
    else if (c === '\n') out += '\\n'
    else if (c === '\t') out += '\\t'
    else if (c === '\r') out += '\\r'
    else if (code < 0x20) out += '\\u' + code.toString(16).padStart(4, '0')
    else out += c
  }
  return out + '"'
}

export function posJson(p: SourcePosition): string {
  const headings = p.lawHeadings.length
    ? `,"law_headings":[${p.lawHeadings.map(quote).join(',')}]`
    : ''
  return (
    `{"file":${quote(p.filename)},"start":{"line":${p.startLine},"character":${p.startColumn}},` +
    `"end":{"line":${p.endLine},"character":${p.endColumn}}${headings}}`
  )
}

function pad(n: number, w: number): string {
  return String(n).padStart(w, '0')
}

/** Value serializers, one per Catala type. */
export const J = {
  unit: ((): string => '{}') as Json<unknown>,
  bool: ((b: boolean) => (b ? 'true' : 'false')) as Json<boolean>,
  int: ((i: bigint) => `"${i}"`) as Json<bigint>,
  money: ((m: bigint): string => {
    const n = m < BigInt(0) ? -m : m
    const c = n % BigInt(100)
    return `"${m < BigInt(0) ? '-' : ''}${n / BigInt(100)}.${c < BigInt(10) ? '0' : ''}${c}"`
  }) as Json<bigint>,
  dec: ((d: Decimal) => (d.den === BigInt(1) ? `"${d.num}"` : `"${d.num}/${d.den}"`)) as Json<Decimal>,
  date: ((d: CDate) => `"${pad(d.year, 4)}-${pad(d.month, 2)}-${pad(d.day, 2)}"`) as Json<CDate>,
  dur: ((d: Duration) => `{"years":${d.years},"months":${d.months},"days":${d.days}}`) as Json<Duration>,
  pos: posJson as Json<SourcePosition>,
  fun: ((): string => '"<function>"') as Json<unknown>,
  any: ((v: unknown): string => anyJson(v)) as Json<unknown>,
  /** Values of external types: their [TO_JSON] method if they define one,
   * otherwise their JSON.stringify form. */
  external: ((v: unknown): string => {
    const f = (v as { [TO_JSON]?: () => string } | null)?.[TO_JSON]
    return typeof f === 'function' ? f.call(v) : JSON.stringify(v) ?? 'null'
  }) as Json<unknown>,
  list:
    <T>(f: Json<T>): Json<readonly T[]> =>
    (l) =>
      `[${l.map((x) => f(x)).join(',')}]`,
  tuple:
    (fs: readonly Json<never>[]): Json<readonly unknown[]> =>
    (t) =>
      `[${fs.map((f, i) => (f as Json<unknown>)(t[i])).join(',')}]`,
  option:
    <T>(f: Json<T>): Json<Option<T>> =>
    (o) =>
      o.tag === 'Absent' ? '"Absent"' : `{"Present":${f(o.value as T)}}`,
  /** A structure: its fields as [name in TypeScript, Catala label, serializer]
   * (a thunk, so that declarations may refer to each other in any order). */
  struct: (fields: () => readonly (readonly [string, string, Json<never>])[]): Json<object> => {
    let fs: readonly (readonly [string, string, Json<never>])[] | undefined
    return (s) => {
      fs ??= fields()
      const r = s as Record<string, unknown>
      return `{${fs.map(([k, label, f]) => `${quote(label)}:${(f as Json<unknown>)(r[k])}`).join(',')}}`
    }
  },
  /** An enumeration: for each tag, its Catala label and the serializer of its
   * payload, [null] for constructors without one. */
  enum: (cases: () => Readonly<Record<string, readonly [string, Json<never> | null]>>): Json<Enum<string, unknown>> => {
    let cs: Readonly<Record<string, readonly [string, Json<never> | null]>> | undefined
    return (e) => {
      cs ??= cases()
      const c = cs[e.tag]
      if (!c) return quote(e.tag)
      const [label, f] = c
      return f ? `{${quote(label)}:${(f as Json<unknown>)(e.value)}}` : quote(label)
    }
  },
}

/** Serializes a value whose type the compiler could not tell (a polymorphic
 * one): structures keep their TypeScript field names, and a [bigint] is taken
 * for an integer. */
function anyJson(v: unknown): string {
  if (v === null) return '{}'
  if (typeof v === 'boolean') return J.bool(v)
  if (typeof v === 'bigint') return J.int(v)
  if (typeof v === 'function') return J.fun(v)
  if (v instanceof Decimal) return J.dec(v)
  if (v instanceof CDate) return J.date(v)
  if (v instanceof Duration) return J.dur(v)
  if (Array.isArray(v)) return J.list(anyJson)(v)
  if (isEnum(v)) return v.value === null ? quote(v.tag) : `{${quote(v.tag)}:${anyJson(v.value)}}`
  if (typeof v === 'object' && Object.getPrototypeOf(v) === Object.prototype)
    return `{${Object.entries(v as object)
      .map(([k, x]) => `${quote(k)}:${anyJson(x)}`)
      .join(',')}}`
  return J.external(v)
}

/** Method an external value may define to give its JSON form. */
export const TO_JSON: unique symbol = Symbol.for('catala.toJson')

// ---------------------------------------------------------------------------
// Trace collection

interface Node {
  /** '{"element":...,"pos":...', without the closing brace */
  readonly head: string
  readonly parent: Node | undefined
  value?: string
  sub?: Node[]
}

let roots: Node[] = []
let current: Node | undefined

/** Opens a trace element, given its JSON up to and including its position. */
export function beginTrace(head: string): void {
  const n: Node = { head, parent: current }
  if (current) (current.sub ??= []).push(n)
  else roots.push(n)
  current = n
}

/** Closes the current trace element, with the JSON of its value if any. */
export function endTrace(value?: string): void {
  if (!current) return
  if (value !== undefined) current.value = value
  current = current.parent
}

/** Adds an error element where the error was raised. */
export function errorTrace(e: unknown): void {
  if (!(e instanceof CatalaError) || e.positions.length === 0) return
  const [p, ...related] = e.positions
  const type = e.kind === 'DateError' ? `DateError(${ocamlString(e.note ?? '')})` : e.kind
  const relatedJson = related.length ? `,"related_pos":[${related.map(posJson).join(',')}]` : ''
  const message = e.note ?? ERROR_MESSAGES[e.kind]
  beginTrace(
    `{"element":{"kind":"error","type":${quote(type)}${relatedJson},"message":${quote(message)}},"pos":${posJson(p!)}`,
  )
  endTrace()
}

/** OCaml's %S: the string literal as OCaml would print it. */
function ocamlString(s: string): string {
  return `"${s.replace(/[\\"]/g, (c) => '\\' + c).replace(/\n/g, '\\n').replace(/\t/g, '\\t').replace(/\r/g, '\\r')}"`
}

export function resetTrace(): void {
  roots = []
  current = undefined
}

function nodeJson(n: Node): string {
  const value = n.value !== undefined ? `,"value":${n.value}` : ''
  const sub = n.sub ? `,"trace":[${n.sub.map(nodeJson).join(',')}]` : ''
  return `${n.head}${value}${sub}}`
}

/** The trace collected since the last [resetTrace], as JSON. */
export function traceJson(): string {
  return `[${roots.map(nodeJson).join(',')}]`
}
