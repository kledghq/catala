// External module Dictionnary_ext (tests/modules/good/dictionnary_ext.catala_en).
import * as R from '@catala-lang/catala-runtime'

/** An immutable map: store returns a copy. Integer keys are bigints, which a
    Map compares by value. */
export type Dictionnary = ReadonlyMap<R.Integer, R.Money>

export function DictionnaryFromJson(pos: R.SourcePosition, json: string): Dictionnary {
  return R.error('AssertionFailed', pos, 'Dictionnary values cannot be read from JSON: ' + json)
}

export const empty: Dictionnary = new Map()

export function store(dict: Dictionnary, key: R.Integer, value: R.Money): Dictionnary {
  return new Map(dict).set(key, value)
}

export function find(dict: Dictionnary, key: R.Integer): R.Option<R.Money> {
  return dict.has(key) ? R.present(dict.get(key) as R.Money) : R.absent
}
