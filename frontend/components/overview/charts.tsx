// Still pictures for the acts. Proportions are illustrative unless a chip says otherwise; the
// traces draw with the scroll (class ink-draw reads the section's --p) and are complete with
// reduced motion.

const mono = { fontFamily: "var(--mono)" } as const;

function T({ x, y, children, anchor = "start", color = "var(--ink2)", size = 10.5, weight = 400 }: { x: number; y: number; children: React.ReactNode; anchor?: "start" | "middle" | "end"; color?: string; size?: number; weight?: number }) {
  return (
    <text x={x} y={y} textAnchor={anchor} fill={color} style={{ ...mono, fontSize: size, fontWeight: weight }}>
      {children}
    </text>
  );
}

/** Act I: informed buys move the pool part of the way; the arbitrageur takes the rest. */
export function UnderReaction({ frac, title, labels = true, height = 420, id }: { frac: number; title: string; labels?: boolean; height?: number; id: string }) {
  const W = 1180, H = height;
  const x0 = 70, x1 = W - 30, y0 = 40, y1 = H - 50;
  const X = (b: number) => x0 + ((x1 - x0) * b) / 12;
  const Y = (v: number) => y1 - ((y1 - y0) * v) / 130;
  const truth: [number, number][] = [[0, 10]], pool: [number, number][] = [[0, 10]];
  const gaps: [number, number, number, number][] = [];
  let v = 10, p = 10;
  for (const tb of [1.2, 4.2, 7.2, 10.2]) {
    const nv = v + 30;
    truth.push([tb, v], [tb, nv]);
    pool.push([tb, p], [tb, p + 30 * frac]);
    const ab = Math.floor(tb) + 1;
    gaps.push([tb, ab, p + 30 * frac, nv]);
    pool.push([ab, p + 30 * frac], [ab, nv]);
    p = nv;
    v = nv;
  }
  truth.push([12, v]);
  pool.push([12, p]);
  const d = (a: [number, number][]) => "M" + a.map(([b, t]) => `${X(b).toFixed(1)} ${Y(t).toFixed(1)}`).join(" L");
  return (
    <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label="Illustrative chart. A dashed true value steps up four times. After each informed buy, the pool’s solid price moves only part of the way and stays there until the next block, when an arbitrageur moves it the rest of the way and keeps the hatched gap, labelled LVR." style={{ display: "block" }}>
      <defs>
        <pattern id={`hatch-${id}`} width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
          <rect width="6" height="6" fill="var(--accent)" fillOpacity="0.08" />
          <line x1="0" y1="0" x2="0" y2="6" stroke="var(--accent)" strokeOpacity="0.45" strokeWidth="1.2" />
        </pattern>
      </defs>
      {Array.from({ length: 13 }, (_, b) => (
        <g key={b}>
          <line x1={X(b)} x2={X(b)} y1={y0 - 10} y2={y1} stroke="var(--grid)" strokeWidth={b % 3 === 0 ? 1.2 : 0.7} />
          <T x={X(b)} y={y1 + 18} anchor="middle" color="var(--ink3)" size={10}>
            {b}
          </T>
        </g>
      ))}
      {Array.from({ length: 14 }, (_, i) => i * 10).map((t) => (
        <line key={t} x1={x0} x2={x1} y1={Y(t)} y2={Y(t)} stroke="var(--grid)" strokeWidth={t % 50 === 0 ? 1.1 : 0.6} />
      ))}
      {[0, 50, 100].map((t) => (
        <T key={t} x={x0 - 10} y={Y(t) + 4} anchor="end" color="var(--ink3)" size={10}>
          {t}
        </T>
      ))}
      <T x={x0} y={y1 + 36} color="var(--ink3)" size={10}>
        BLOCK →
      </T>
      <T x={x0 - 10} y={y0 - 18} color="var(--ink3)" size={10}>
        TICKS
      </T>
      <T x={x1} y={y0 - 18} anchor="end">
        {title}
      </T>
      <g className="fade-in">
        {gaps.map(([a, b, lo, hi], i) => (
          <g key={i}>
            <rect x={X(a)} y={Y(hi)} width={X(b) - X(a)} height={Y(lo) - Y(hi)} fill={`url(#hatch-${id})`} />
            <rect x={X(a)} y={Y(hi)} width={X(b) - X(a)} height={Y(lo) - Y(hi)} fill="none" stroke="var(--accent)" strokeWidth="0.8" strokeOpacity="0.6" />
            <path d={`M${X(b)} ${Y(lo)} L${X(b)} ${Y(hi)} M${X(b) - 5} ${Y(hi) + 8} L${X(b)} ${Y(hi)} L${X(b) + 5} ${Y(hi) + 8}`} fill="none" stroke="var(--ink)" strokeWidth="1.4" />
          </g>
        ))}
      </g>
      <path d={d(truth)} fill="none" stroke="var(--ink)" strokeWidth="1.3" strokeDasharray="5 4" />
      <path d={d(pool)} pathLength={1} className="ink-draw" fill="none" stroke="var(--ink)" strokeWidth="2" />
      {labels ? (
        <g>
          <T x={(X(gaps[1][0]) + X(gaps[1][1])) / 2} y={(Y(gaps[1][2]) + Y(gaps[1][3])) / 2 + 4} anchor="middle" color="var(--accent)" size={12} weight={500}>
            LVR
          </T>
          <T x={X(gaps[1][1]) + 10} y={Y(gaps[1][3]) + 22} color="var(--ink)">
            arbitrageur restores the price
          </T>
          <T x={X(gaps[1][1]) + 10} y={Y(gaps[1][3]) + 36}>and keeps the gap, from the LPs</T>
          <line x1={X(gaps[0][0])} y1={Y(gaps[0][2])} x2={X(gaps[0][0]) - 6} y2={Y(gaps[0][2]) + 40} stroke="var(--ink3)" strokeWidth="0.8" />
          <T x={X(gaps[0][0]) - 6} y={Y(gaps[0][2]) + 54} anchor="middle" color="var(--ink)">
            informed buy moves the pool
          </T>
          <T x={X(gaps[0][0]) - 6} y={Y(gaps[0][2]) + 68} anchor="middle">
            by its own size, and stops
          </T>
          <T x={X(gaps[2][0]) - 8} y={Y(gaps[2][3]) - 10} anchor="end" color="var(--ink)">
            true value, unseen
          </T>
        </g>
      ) : null}
    </svg>
  );
}

/** Act II: a fee opens a gap around the price; the belief moves the price itself. */
export function FeeVsBelief() {
  const W = 640, H = 300;
  const step = (W - 40) / 12, cx = 20 + 6 * step, q = cx + 3.2 * step;
  const axis = (y: number, title: string) => (
    <g>
      <T x={0} y={y - 34}>
        {title}
      </T>
      <line x1="20" x2={W - 20} y1={y} y2={y} stroke="var(--ink)" strokeWidth="1" />
      {Array.from({ length: 13 }, (_, i) => (
        <line key={i} x1={20 + i * step} x2={20 + i * step} y1={y} y2={y - (i % 3 === 0 ? 8 : 4)} stroke="var(--ink)" strokeWidth="1" />
      ))}
    </g>
  );
  return (
    <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label="Two price axes. Top: a fee opens a gap around the curve price; the buyer pays more and the seller gets less. Bottom: the belief moves the quote itself to P times e to the delta; the buyer pays slightly more and the seller receives slightly more, at the same shifted price." style={{ display: "block" }}>
      <defs>
        <marker id="fvb-a" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="7" markerHeight="7" orient="auto">
          <path d="M0 0 L8 4 L0 8" fill="none" stroke="var(--ink2)" strokeWidth="1.2" />
        </marker>
        <marker id="fvb-b" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="7" markerHeight="7" orient="auto">
          <path d="M0 0 L8 4 L0 8" fill="none" stroke="var(--accent)" strokeWidth="1.2" />
        </marker>
      </defs>
      {axis(110, "A FEE · UNSIGNED · 0.30%")}
      {axis(250, "THE BELIEF · SIGNED · δ = +40 BP")}
      <line x1={cx} x2={cx} y1="70" y2="118" stroke="var(--ink)" strokeWidth="1.6" />
      <T x={cx} y={134} anchor="middle" color="var(--ink)">
        P curve
      </T>
      <path d={`M${cx} 84 L${cx + 2.4 * step} 84`} stroke="var(--ink2)" strokeWidth="1.2" markerEnd="url(#fvb-a)" />
      <T x={cx + 2.4 * step + 6} y={88} color="var(--ink)">
        buyer pays more
      </T>
      <path d={`M${cx} 98 L${cx - 2.4 * step} 98`} stroke="var(--ink2)" strokeWidth="1.2" markerEnd="url(#fvb-a)" />
      <T x={cx - 2.4 * step - 6} y={102} anchor="end" color="var(--ink)">
        seller gets less
      </T>
      <line x1={cx} x2={cx} y1="214" y2="258" stroke="var(--ink)" strokeWidth="1" strokeDasharray="3 3" />
      <T x={cx} y={274} anchor="middle">
        P curve
      </T>
      <path d={`M${cx} 236 L${q - 4} 236`} stroke="var(--accent)" strokeWidth="1.4" markerEnd="url(#fvb-b)" />
      <line x1={q} x2={q} y1="196" y2="258" stroke="var(--accent)" strokeWidth="2" />
      <T x={q} y={274} anchor="middle" color="var(--accent)">
        P·e^δ
      </T>
      <T x={q + 10} y={206} color="var(--ink)">
        buyer pays slightly more
      </T>
      <T x={q + 10} y={222} color="var(--ink)">
        seller receives slightly more
      </T>
    </svg>
  );
}

/** Act III: the attack, before and after walk pricing. Measured by test/AtomicHarvest.t.sol. */
export function HarvestBars() {
  const W = 560, H = 170, z = 290, sc = 1.35;
  return (
    <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label="Before the fix the attack paid the attacker 141 ether. Priced along its own walk, the same transaction loses the attacker 175 ether." style={{ display: "block" }}>
      <line x1={z} x2={z} y1="10" y2={H - 20} stroke="var(--ink)" strokeWidth="1" />
      <T x={z} y={H - 4} anchor="middle" color="var(--ink3)" size={10}>
        0 ether to the attacker
      </T>
      <rect x={z} y="30" width={141 * sc} height="34" fill="var(--crit)" fillOpacity="0.12" stroke="var(--crit)" strokeWidth="1" />
      <T x={z + 141 * sc + 8} y={53} color="var(--crit)" size={14} weight={500}>
        +141
      </T>
      <T x={z - 10} y={44} anchor="end" color="var(--ink)">
        BEFORE · priced at the
      </T>
      <T x={z - 10} y={58} anchor="end">
        belief it found
      </T>
      <rect x={z - 175 * sc} y="90" width={175 * sc} height="34" fill="var(--ok)" fillOpacity="0.12" stroke="var(--ok)" strokeWidth="1" />
      <T x={z - 175 * sc - 8} y={113} anchor="end" color="var(--ok)" size={14} weight={500}>
        −175
      </T>
      <T x={z + 10} y={104} color="var(--ink)">
        AFTER · priced along
      </T>
      <T x={z + 10} y={118}>its own walk</T>
    </svg>
  );
}

/** Act IV: a held price against the slow, lagged average of block openings. */
export function ReferenceChart() {
  const W = 1180, H = 400, x0 = 70, x1 = W - 170, y0 = 40, y1 = H - 50, N = 64, held = 1989;
  const X = (b: number) => x0 + ((x1 - x0) * b) / N;
  const Y = (v: number) => y1 - ((y1 - y0) * (v + 150)) / 2350;
  let d = `M${X(0)} ${Y(0)}`;
  for (let b = 0; b < N; b++) d += ` L${X(b + 0.08)} ${Y(0)} L${X(b + 0.86)} ${Y(0)} L${X(b + 0.92)} ${Y(held)} L${X(b + 1)} ${Y(held)} L${X(b + 1.04)} ${Y(0)}`;
  // the hook folds the PREVIOUS block's opening into the average, at 1/64 a block
  const avg: [number, number][] = [[0, 0]];
  let a = 0, prev = 0;
  for (let b = 1; b <= N; b++) {
    a += (prev - a) / 64;
    prev = held;
    avg.push([b, a]);
  }
  const ad = "M" + avg.map(([b, v]) => `${X(b).toFixed(1)} ${Y(v).toFixed(1)}`).join(" L");
  const b44 = 45, v44 = avg[b44][1], vEnd = avg[N][1];
  return (
    <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label="Over 64 blocks an attacker pushes the price 22% high at the end of every block and an arbitrageur restores it at the start of the next. Each block opens at the false price, but the slow, lagged average of openings, weighted 1/64 per block, rises only gradually, needing about 44 boundaries to move halfway." style={{ display: "block" }}>
      {Array.from({ length: N / 4 + 1 }, (_, i) => i * 4).map((b) => (
        <g key={b}>
          <line x1={X(b)} x2={X(b)} y1={y0} y2={y1} stroke="var(--grid)" strokeWidth={b % 16 === 0 ? 1.1 : 0.6} />
          {b % 8 === 0 ? (
            <T x={X(b)} y={y1 + 18} anchor="middle" color="var(--ink3)" size={10}>
              {b}
            </T>
          ) : null}
        </g>
      ))}
      {[0, 500, 1000, 1500, 2000].map((v) => (
        <g key={v}>
          <line x1={x0} x2={x1} y1={Y(v)} y2={Y(v)} stroke="var(--grid)" strokeWidth="0.7" />
          <T x={x0 - 10} y={Y(v) + 4} anchor="end" color="var(--ink3)" size={10}>
            {v === 0 ? "0" : "+" + v}
          </T>
        </g>
      ))}
      <path d={d} fill="none" stroke="var(--ink)" strokeWidth="0.6" strokeOpacity="0.22" />
      <g className="fade-in">
        {Array.from({ length: N }, (_, i) => i + 1).map((b) => (
          <path key={b} d={`M${X(b)} ${Y(held) - 9} l-3.5 -6 h7 Z`} fill="var(--ink)" />
        ))}
      </g>
      <path d={ad} pathLength={1} className="ink-draw" fill="none" stroke="var(--accent)" strokeWidth="2.4" />
      <line x1={x0} x2={x1} y1={Y(0)} y2={Y(0)} stroke="var(--ink)" strokeWidth="1.2" strokeDasharray="5 4" />
      <T x={x1 + 10} y={Y(held) + 4} color="var(--ink)">
        opening price
      </T>
      <T x={x1 + 10} y={Y(held) + 18}>held 22% high</T>
      <T x={x1 + 10} y={Y(vEnd) + 4} color="var(--accent)">
        slow average
      </T>
      <T x={x1 + 10} y={Y(vEnd) + 18}>1/64 a block, lagged 1</T>
      <T x={x1 + 10} y={Y(0) + 4} color="var(--ink)">
        fair price
      </T>
      <line x1={X(b44)} y1={Y(v44)} x2={X(b44)} y2={Y(v44) + 70} stroke="var(--ink3)" strokeWidth="0.8" />
      <T x={X(b44)} y={Y(v44) + 84} anchor="middle" color="var(--ink)">
        ~44 boundaries to move it halfway,
      </T>
      <T x={X(b44)} y={Y(v44) + 98} anchor="middle">
        each one open to arbitrage
      </T>
      <T x={X(6)} y={Y(held) - 26}>▼ read before the block’s first swap</T>
      <T x={x0} y={y1 + 36} color="var(--ink3)" size={10}>
        BLOCKS OF A HELD PRICE → · TICKS ABOVE FAIR ↑
      </T>
    </svg>
  );
}
