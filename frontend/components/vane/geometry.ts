// Geometry of the instrument, shared by every vane on the site: the hero, the acts, the
// live dial and the title card. One drawing, one light, one projection.
//
// The plate outline is the logo's own arrow (frontend/public/brand/vane-mark.svg), so the
// mark is literally the instrument at rest. Coordinates are in the scene's 820 x 780 viewBox.

export const VIEW_W = 820;
export const VIEW_H = 780;

/** Camera elevation above the horizon. */
export const ELEV = (24 * Math.PI) / 180;
export const SE = Math.sin(ELEV);
export const CE = Math.cos(ELEV);

/** Rose: centre, outer and inner radius of the brass ring (plan units). */
export const RCX = 372;
export const RCY = 636;
export const RR = 292;
export const RIN = 256;

/** Screen y of the hub, and the hub's height above the rose in plan units. */
export const PY = 262;
export const H_PLAN = (RCY - PY) / CE;

/** Barograph drum: centre x, top y, radius, height; the paper band inside the brass caps. */
export const DCX = 652;
export const DTY = 96;
export const RD = 96;
export const DH = 214;
export const RYD = RD * SE;
export const PAPER_T = DTY + 16;
export const PAPER_B = DTY + DH - 16;

/** Belief cap in ticks (±1% is ±100.005 ticks; the scale is graduated to ±100). */
export const CAP_TICKS = 100;
/** The vane's angle at the cap. The stops sit at ±60° on the rose. */
export const CAP_DEG = 60;

type Pt = [number, number];

/** Plate outlines in local coordinates: u along the arrow (tail +), w vertical (down +). */
export const HEAD: Pt[] = [[-235.8, 0.0], [-229.38, -1.89], [-223.07, -3.75], [-216.89, -5.57], [-210.86, -7.33], [-204.97, -9.0], [-199.25, -10.56], [-193.7, -12.0], [-188.34, -13.28], [-183.17, -14.39], [-178.2, -15.3], [-174.69, -13.68], [-171.17, -12.07], [-167.65, -10.46], [-164.1, -8.88], [-160.54, -7.31], [-156.95, -5.77], [-153.32, -4.27], [-149.66, -2.8], [-145.95, -1.38], [-142.2, 0.0], [-145.95, 1.38], [-149.66, 2.8], [-153.32, 4.27], [-156.95, 5.77], [-160.54, 7.31], [-164.1, 8.88], [-167.65, 10.46], [-171.17, 12.07], [-174.69, 13.68], [-178.2, 15.3], [-183.17, 14.39], [-188.34, 13.28], [-193.7, 12.0], [-199.25, 10.56], [-204.97, 9.0], [-210.86, 7.33], [-216.89, 5.57], [-223.07, 3.75], [-229.38, 1.89], [-235.8, 0.0]];
export const TAIL: Pt[] = [[104.4, 0.0], [112.08, -3.89], [121.12, -8.01], [131.58, -12.36], [143.54, -16.96], [157.05, -21.82], [172.18, -26.96], [189.0, -32.37], [207.56, -38.07], [227.94, -44.08], [250.2, -50.4], [246.4, -45.03], [242.55, -39.71], [238.69, -34.44], [234.82, -29.23], [230.96, -24.07], [227.13, -18.97], [223.34, -13.92], [219.61, -8.93], [215.96, -3.99], [212.4, 0.9], [215.96, 5.79], [219.6, 10.73], [223.29, 15.72], [227.02, 20.77], [230.74, 25.88], [234.43, 31.03], [238.07, 36.24], [241.63, 41.51], [245.08, 46.83], [248.4, 52.2], [226.63, 45.83], [206.64, 39.69], [188.38, 33.78], [171.79, 28.12], [156.83, 22.73], [143.42, 17.6], [131.53, 12.75], [121.1, 8.19], [112.08, 3.94], [104.4, 0.0]];
export const SHAFT: Pt[] = [[-153.0, -2.52], [117.0, -2.52], [117.0, 2.52], [-153.0, 2.52]];
export const SPEAR: Pt[] = [[372.0, 122.0], [374.7, 154.4], [382.8, 192.2], [384.6, 212.0], [382.8, 223.7], [377.4, 233.6], [372.0, 242.6], [366.6, 233.6], [361.2, 223.7], [359.4, 212.0], [361.2, 192.2], [369.3, 154.4]];

/** Angle of the vane, in radians, for a belief in ticks. Positive belief turns the head back. */
export function phiForTicks(ticks: number): number {
  const t = Math.max(-CAP_TICKS, Math.min(CAP_TICKS, ticks));
  return ((t / CAP_TICKS) * CAP_DEG * Math.PI) / 180;
}

/** Projects a vertical plate rotated by phi about the mast. */
export function plate(L: Pt[], phi: number): Pt[] {
  const c = Math.cos(phi), s = Math.sin(phi);
  return L.map(([u, w]) => [RCX + u * c, PY + w * CE + u * s * SE]);
}

/** The plate's shadow on the rose, under a high light from back left. */
export function shadow(L: Pt[], phi: number): Pt[] {
  const c = Math.cos(phi), s = Math.sin(phi);
  return L.map(([u, w]) => {
    const h = H_PLAN - w;
    return [RCX + u * c + 0.16 * h * 0.78, RCY + (u * s + 0.16 * h * 0.62) * SE];
  });
}

/** A thin needle on the rose, coaxial with the mast, pointing where the head points. */
export function needle(phi: number): Pt[] {
  const th = Math.PI - phi, r = RIN - 6, ct = Math.cos(th), sn = Math.sin(th);
  const tip: Pt = [RCX + r * ct, RCY - r * sn * SE];
  const back: Pt = [RCX - 34 * ct, RCY + 34 * sn * SE];
  const mid: Pt = [RCX + 40 * ct, RCY - 40 * sn * SE];
  const pp: Pt = [sn * 3.2, ct * 3.2 * SE];
  return [tip, [mid[0] + pp[0], mid[1] + pp[1]], back, [mid[0] - pp[0], mid[1] - pp[1]]];
}

/** A point on the drum's paper: alpha in degrees from the front, h down from the paper top. */
export function drumPt(alphaDeg: number, h: number): Pt {
  const a = (alphaDeg * Math.PI) / 180;
  return [DCX + RD * Math.sin(a), PAPER_T + h + RYD * Math.cos(a)];
}

/** Screen position of a reading on the rose for a belief in ticks, at radius r. */
export function rosePt(ticks: number, r: number): Pt {
  const th = ((180 - (ticks / CAP_TICKS) * CAP_DEG) * Math.PI) / 180;
  return [RCX + r * Math.cos(th), RCY - r * Math.sin(th) * SE];
}

export function pts(p: Pt[]): string {
  let s = "";
  for (const [x, y] of p) s += x.toFixed(1) + "," + y.toFixed(1) + " ";
  return s.trim();
}

/** Maps a series onto the drum, oldest at the left edge, newest at the pen (front). */
export function tracePath(values: number[], lo: number, hi: number, a0 = -84, a1 = 0): { d: string; last: Pt } {
  const n = values.length;
  const span = PAPER_B - PAPER_T - 10;
  let d = "";
  let last: Pt = [DCX, PAPER_T];
  for (let i = 0; i < n; i++) {
    const a = a0 + ((a1 - a0) * i) / Math.max(1, n - 1);
    const p = drumPt(a, 5 + span * (1 - (values[i] - lo) / (hi - lo || 1)));
    d += (i ? " L" : "M") + p[0].toFixed(1) + " " + p[1].toFixed(1);
    last = p;
  }
  return { d, last };
}
