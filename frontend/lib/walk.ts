// The walk pricing of Act III, as a worked example. The hook prices a swap at the average
// of the clamped belief across its own walk (BeliefState.walkAverage), so what it collects
// or pays is G(x1) - G(x0) with G the antiderivative of the clamp. These are the same
// formulas at illustrative units: 20 bp of belief per flow unit, capped at 100 bp.

export const SLOPE_BP = 20; // bp of belief per flow unit
export const CAP_BP = 100; // the ±1% cap
export const CAP_X = CAP_BP / SLOPE_BP; // walk position where the cap is reached: 5

export function clampBelief(x: number): number {
  return Math.max(-CAP_BP, Math.min(CAP_BP, SLOPE_BP * x));
}

/** G(x) = ∫₀ˣ clamp(t) dt, in bp × flow units. Even in x. */
export function G(x: number): number {
  const m = Math.abs(x);
  if (m <= CAP_X) return (SLOPE_BP * x * x) / 2;
  return CAP_BP * m - (CAP_BP * CAP_X) / 2;
}

/** What the reserve collects (+) or pays (−) for a swap that walks x0 → x1. */
export function take(x0: number, x1: number): number {
  return G(x1) - G(x0);
}

export interface Trade {
  x0: number;
  x1: number;
}

export function net(trades: Trade[]): number {
  return trades.reduce((s, t) => s + take(t.x0, t.x1), 0);
}
