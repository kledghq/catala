// External module Text (tests/modules/good/text.catala_en).
import * as R from '@catala-lang/catala-runtime'

/** Text is a JavaScript string: the runtime compares strings by value. */
export type Text = string

/** A JSON string literal, as the OCaml implementation writes it. */
export function TextFromJson(pos: R.SourcePosition, json: string): Text {
  let v: unknown
  try {
    v = JSON.parse(json)
  } catch {
    return R.error('AssertionFailed', pos, 'Invalid JSON input for type string')
  }
  if (typeof v !== 'string') return R.error('AssertionFailed', pos, 'Invalid JSON input for type string')
  return v
}

export const foo: Text = 'foo\\'
export const bar: Text = 'bąr'
export const fortytwo: Text = '42'

export function ofInt(x: R.Integer): Text {
  return String(x)
}
