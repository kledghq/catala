// External module Prorata_external (tests/modules/good/prorata_external.catala_en),
// ported from python/prorata_external.py.
import * as R from '@catala-lang/catala-runtime'

const sum = (ms: readonly R.Money[]): R.Money => ms.reduce((a, b) => a + b, BigInt(0))
const P = R.pos('prorata_external.catala_en', 0, 0, 0, 0, [])

/** Shares of amount in proportion to weights; the last share takes the
    rounding remainder. */
export function prorata(amount: R.Money, weights: readonly R.Money[]): readonly R.Money[] {
  const total = sum(weights)
  const result = weights.map((w) => R.multMonRat(amount, R.divMonMon(P, w, total)))
  result[result.length - 1] += amount - sum(result)
  return result
}

/** Shares computed one after the other on what remains, so rounding errors
    are spread along the list. */
export function prorata2(amount: R.Money, weights: readonly R.Money[]): readonly R.Money[] {
  let remWeight = sum(weights)
  let rem = amount
  const result: R.Money[] = []
  for (const w of weights) {
    const a = R.multMonRat(rem, R.divMonMon(P, w, remWeight))
    remWeight -= w
    rem -= a
    result.push(a)
  }
  return result
}
