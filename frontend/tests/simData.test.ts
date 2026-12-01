import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { select, summarize, heatCell, type SimRow } from "../lib/simData.ts";

const sim = JSON.parse(readFileSync(new URL("../generated/sim.json", import.meta.url), "utf8"));
const rows: SimRow[] = sim.rows;
const r2 = (x: number) => Math.round(x * 100) / 100;

test("the calibration grid is 306 replays", () => {
  assert.equal(sim.calibrationReplays, 306);
});

test("the shipped row matches the README's table", () => {
  const at = (m: number) => summarize(select(rows, 200, 5, m))!;
  const expect: [number, number, string, number, number][] = [
    [0, 1.28, "0 of 6", 0, 0],
    [0.8, 3.22, "5 of 6", 0.24, 0.1],
    [0.9, 3.86, "6 of 6", 1.79, 1.29],
    [0.95, 4.25, "5 of 5", 6.49, 8.71],
  ];
  for (const [m, vr, live, lvr, res] of expect) {
    const s = at(m);
    assert.equal(r2(s.vr), vr, `vr at ${m}`);
    assert.equal(`${s.live} of ${s.n}`, live, `live at ${m}`);
    assert.equal(r2(s.lvr), lvr, `lvr at ${m}`);
    assert.equal(r2(s.reserve), res, `reserve at ${m}`);
  }
  assert.equal(r2(at(0.95).lvrMax), 11.22);
});

test("the calibration moved the mean from 0.54% (placeholder) to 3.93% (shipped)", () => {
  assert.equal(r2(heatCell(rows, 20, 20)!), 0.54);
  assert.equal(r2(heatCell(rows, 200, 5)!), 3.93);
});

test("a random walk never switched the gain on, and no run lost reserve or worsened LVR", () => {
  const calibration = rows.filter((r) => r[2] !== 0.8);
  assert.ok(calibration.filter((r) => r[2] === 0).every((r) => r[7] === 0));
  assert.ok(rows.every((r) => r[5] >= 0));
  assert.ok(rows.every((r) => r[4] >= 0));
});

test("cells that were not run stay empty", () => {
  assert.equal(heatCell(rows, 20, 2), null);
  assert.equal(heatCell(rows, 400, 20), null);
});
