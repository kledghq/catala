// External module Text_dict (tests/modules/good/text_dict.catala_en).
import * as R from '@catala-lang/catala-runtime'
import * as text from './Text.js'
import * as modDef from './Mod_def.js'

export type Text_dict = ReadonlyMap<text.Text, modDef.ModDef>

export function Text_dictFromJson(pos: R.SourcePosition, json: string): Text_dict {
  return R.error('AssertionFailed', pos, 'Text_dict values cannot be read from JSON: ' + json)
}

export const empty: Text_dict = new Map()

export function store(dict: Text_dict, key: text.Text, value: modDef.ModDef): Text_dict {
  return new Map(dict).set(key, value)
}

export function find(dict: Text_dict, key: text.Text): R.Option<modDef.ModDef> {
  return dict.has(key) ? R.present(dict.get(key) as modDef.ModDef) : R.absent
}
