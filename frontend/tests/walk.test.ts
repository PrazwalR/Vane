import { test } from "node:test";
import assert from "node:assert/strict";
import { G, take, net, clampBelief, CAP_BP } from "../lib/walk.ts";

test("the worked example in Act III nets to exactly zero", () => {
  const trades = [
    { x0: 0, x1: 3 },
    { x0: 3, x1: 6 },
    { x0: 6, x1: 2 },
    { x0: 2, x1: 0 },
  ];
  assert.deepEqual(trades.map((t) => take(t.x0, t.x1)), [90, 260, -310, -40]);
  assert.equal(net(trades), 0);
});

test("any sequence that returns the walk to its start nets to zero", () => {
  let seed = 7;
  const rnd = () => ((seed = (seed * 1103515245 + 12345) % 2 ** 31) / 2 ** 31);
  for (let run = 0; run < 200; run++) {
    let x = Math.round(rnd() * 8 - 4);
    const start = x;
    const trades = [];
    for (let i = 0; i < 1 + Math.floor(rnd() * 9); i++) {
      const x1 = Math.max(-8, Math.min(8, x + Math.round(rnd() * 8 - 4)));
      trades.push({ x0: x, x1 });
      x = x1;
    }
    trades.push({ x0: x, x1: start });
    assert.ok(Math.abs(net(trades)) < 1e-9, `run ${run} netted ${net(trades)}`);
  }
});

test("the clamp holds at the cap and G grows linearly past it", () => {
  assert.equal(clampBelief(9), CAP_BP);
  assert.equal(clampBelief(-9), -CAP_BP);
  assert.equal(G(6) - G(5), CAP_BP);
  assert.equal(G(-3), G(3));
});

test("walking away from zero pays the reserve; walking back is paid by it", () => {
  assert.ok(take(0, 2) > 0);
  assert.ok(take(0, -2) > 0);
  assert.ok(take(2, 0) < 0);
});
