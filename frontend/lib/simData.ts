// Reductions over the recorded replays in generated/sim.json. Nothing is simulated here:
// every number the Simulation view shows is a mean, count or range over rows the replay
// engine wrote. Kept free of imports so the tests can run it directly.

export type SimRow = [
  thetaDiv: number,
  horizonK: number,
  momentum: number,
  seed: number,
  lvrReductionPct: number,
  reserveChangeEth: number,
  vr5: number,
  gainWentLive: 0 | 1,
];

export const THETAS = [20, 50, 100, 200, 400];
export const HORIZONS = [2, 3, 5, 10, 20];
export const MOMENTA = [0, 0.8, 0.9, 0.95];
export const SHIPPED = { thetaDiv: 200, horizonK: 5 };

/**
 * One momentum-0.95 seed ran the price out of the pool's liquidity band, where arbitrage
 * profit stops measuring LVR. The repository reports it separately (README, simulator
 * findings) and so does every mean here. It is the run that found the empty-ticks bug.
 */
export function outOfBand(r: SimRow): boolean {
  return r[2] === 0.95 && r[3] === 5;
}

export function select(rows: SimRow[], thetaDiv: number, horizonK: number, momentum: number): SimRow[] {
  return rows.filter((r) => r[0] === thetaDiv && r[1] === horizonK && r[2] === momentum);
}

export interface Summary {
  n: number;
  lvr: number; // mean LVR reduction, percent
  lvrMin: number;
  lvrMax: number;
  reserve: number; // mean reserve change, ETH
  vr: number; // mean whole-run VR(5)
  live: number; // seeds where the gain went live
}

export function summarize(rows: SimRow[]): Summary | null {
  const rs = rows.filter((r) => !outOfBand(r));
  if (!rs.length) return null;
  const mean = (f: (r: SimRow) => number) => rs.reduce((s, r) => s + f(r), 0) / rs.length;
  const l = rs.map((r) => r[4]);
  return {
    n: rs.length,
    lvr: mean((r) => r[4]),
    lvrMin: Math.min(...l),
    lvrMax: Math.max(...l),
    reserve: mean((r) => r[5]),
    vr: mean((r) => r[6]),
    live: rs.filter((r) => r[7] === 1).length,
  };
}

/** Mean LVR reduction over the trending runs (0.9 and 0.95) for one (theta, K) cell. */
export function heatCell(rows: SimRow[], thetaDiv: number, horizonK: number): number | null {
  const rs = rows.filter((r) => r[0] === thetaDiv && r[1] === horizonK && (r[2] === 0.9 || r[2] === 0.95) && !outOfBand(r));
  if (!rs.length) return null;
  return rs.reduce((s, r) => s + r[4], 0) / rs.length;
}
