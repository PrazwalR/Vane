// The illustrative model behind the hero instrument. It is a picture of the mechanism,
// not the mechanism: no swap is submitted and nothing here is read from the chain. It
// keeps the parts of src/VaneHook.sol that decide whether the vane turns, in the hook's
// own order, so the picture cannot behave in a way the hook would not:
//
//   - flow is netted within a block before it does anything (beforeSwap rolls the block);
//   - the belief is committed by the walked flow and only then decayed (_advanceBlock);
//   - the gain is re-read every K blocks from a variance ratio, and is non-zero only when
//     the open-loop term sqrt(VR) - 2 is positive, i.e. VR > 4 (SIMULATOR-FINDINGS.md §2);
//   - a falling gain revises the belief down in proportion (BeliefState.revise);
//   - the belief never passes its cap (BeliefState.update clamps it).
//
// What is simplified, and said so on the page: the controller is a plain step toward the
// open-loop gain instead of VarianceRatio.step, flow stands in for tick returns (they are
// proportional on a curve), and the decay is ten times faster than the shipped 1/200 per
// block so that a person can watch the vane come back to rest.

export const HORIZON_K = 5;
export const CAP = 100; // ticks, the ±1% stops
export const THETA_SHOWN = 1 / 20; // shipped: 1/200 per block, shown 10x faster
export const GAIN_SCALE = 0.25; // gainScale, the stated quarter
export const GAIN_K0 = 150; // illustrative depth: belief ticks per unit of open-loop gain
export const CONTROLLER_STEP = 0.6; // simplified controller: fraction of the gap closed per reading
export const VAR_EWMA = 0.9; // per block (shipped 0.99), faster so a person can see it move
export const VARK_EWMA = 0.6; // per reading
export const FLOW_PER_UNIT = 260; // pointer pixels of net motion per unit of illustrative flow

export type Rng = () => number;

export interface WindModel {
  delta: number; // belief, in ticks
  kappa: number; // gain, belief ticks per unit of flow
  var1: number; // per-block variance of net flow
  varK: number; // horizon variance of net flow, per block
  vr: number; // variance ratio at the last reading
  flows: number[]; // recent per-block net flow
  acc: number; // pointer motion accumulated in the current block
  since: number; // blocks since the last reading
  block: number;
  curve: number[]; // curve price, illustrative ticks, for the drum
  quote: number[]; // curve times e^delta, for the drum
  reserve: number; // the counterweight, illustrative units
  readings: number;
}

export interface BlockEvent {
  flow: number; // net flow of the block, in units
  take: number; // what the reserve collected (+) or paid (-), priced at the walk's average
  withBelief: boolean; // flow ran with the belief, so the trader paid the offset
  reading: boolean; // a horizon reading ran at this block
}

export function gaussian(rng: Rng): number {
  const u = 1 - rng();
  const v = rng();
  return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * v);
}

/** A small seeded generator so tests and the first paint are reproducible. */
export function seeded(seed: number): Rng {
  let s = seed >>> 0 || 1;
  return () => {
    s ^= s << 13;
    s >>>= 0;
    s ^= s >>> 17;
    s ^= s << 5;
    s >>>= 0;
    return s / 4294967296;
  };
}

export function createModel(rng: Rng, history = 48): WindModel {
  const curve: number[] = [];
  let c = 0;
  for (let i = 0; i < history; i++) {
    c += gaussian(rng) * 1.2;
    curve.push(c);
  }
  return {
    delta: 0,
    kappa: 0,
    var1: 0.02,
    varK: 0.02,
    vr: 1,
    flows: [],
    acc: 0,
    since: 0,
    block: 112,
    curve,
    quote: curve.slice(),
    reserve: 5000,
    readings: 0,
  };
}

const clamp = (v: number, a: number, b: number) => (v < a ? a : v > b ? b : v);

/** The open-loop gain: zero unless sqrt(VR) > 2, which is VR > 4. */
export function openLoopGain(vr: number): number {
  return Math.max(0, Math.sqrt(Math.max(0, vr)) - 2) * GAIN_SCALE * GAIN_K0;
}

/**
 * Rolls one block. `extraFlow` is net flow added by a scripted wind, in units; the pointer
 * contributes through `m.acc`. Background noise flow arrives every block, as it would in a
 * real pool, which is also what lets the belief come back to rest: the hook only updates
 * when a swap arrives.
 */
export function stepBlock(m: WindModel, rng: Rng, extraFlow = 0, noise = 0.1): BlockEvent {
  const y = clamp(m.acc / FLOW_PER_UNIT + extraFlow, -1.4, 1.4) + gaussian(rng) * noise;
  m.acc = 0;

  // Commit the walked belief at the gain it was priced at, then decay it.
  const d0 = m.delta;
  const walked = clamp(d0 + m.kappa * y, -CAP, CAP);
  const avg = (d0 + walked) / 2;
  m.delta = walked * (1 - THETA_SHOWN);

  m.var1 = VAR_EWMA * m.var1 + (1 - VAR_EWMA) * y * y;
  m.flows.push(y);
  if (m.flows.length > 60) m.flows.shift();
  m.since++;

  let reading = false;
  if (m.since >= HORIZON_K && m.flows.length >= HORIZON_K) {
    let sK = 0;
    for (let i = m.flows.length - HORIZON_K; i < m.flows.length; i++) sK += m.flows[i];
    m.varK = VARK_EWMA * m.varK + (1 - VARK_EWMA) * ((sK * sK) / HORIZON_K);
    m.vr = m.varK / Math.max(m.var1, 0.004);
    const open = openLoopGain(m.vr);
    let next = m.kappa + CONTROLLER_STEP * (open - m.kappa);
    if (next < 0.05) next = 0;
    // A gain that falls takes the belief down with it.
    if (next < m.kappa && m.kappa > 0) m.delta = (m.delta * next) / m.kappa;
    m.kappa = next;
    m.since = 0;
    m.readings++;
    reading = true;
  }

  // Priced at the average belief across the swap's own walk.
  const take = y * avg * 0.08;
  m.reserve += take;

  const c = m.curve[m.curve.length - 1] + 5.5 * y + gaussian(rng) * 0.7;
  m.curve.push(c);
  m.curve.shift();
  m.quote.push(c + m.delta * 0.45);
  m.quote.shift();
  m.block++;

  return { flow: y, take, withBelief: take > 0, reading };
}

/** Scripted winds for touch, keyboard and the buttons: net flow per block. */
export function scriptedFlow(kind: "steady" | "gusts", blockIndex: number): number {
  if (kind === "steady") return 0.88;
  return blockIndex % 2 === 0 ? 0.92 : -0.92;
}
