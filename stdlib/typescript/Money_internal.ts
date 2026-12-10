// Hand-written implementation of Money_internal, ported from
// stdlib/ocaml/money_internal.ml (bigint division truncates, like Z.div).
import * as R from '@kledg/catala-runtime'

export function roundToDecimal(m: R.Money, n: R.Integer): R.Money {
  if (n >= 2n) return m
  if (n === 1n) return R.roundMoney(m * 10n) / 10n
  const pow10 = 10n ** -n
  return R.roundMoney(m / pow10) * pow10
}
